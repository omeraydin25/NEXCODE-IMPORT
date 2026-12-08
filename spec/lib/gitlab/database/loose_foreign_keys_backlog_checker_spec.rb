# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Database::LooseForeignKeysBacklogChecker, feature_category: :database do
  let(:logger) { instance_double(Gitlab::AppLogger, info: nil, warn: nil, error: nil) }

  describe '.run' do
    it 'runs the checker for every gitlab_shared connection' do
      base_model = class_double(ApplicationRecord, connection: ApplicationRecord.connection)
      instance = instance_double(described_class, run: [])

      allow(Gitlab::Database).to receive(:database_base_models_with_gitlab_shared)
        .and_return({ 'main' => base_model })

      expect(described_class).to receive(:new)
        .with(base_model.connection, 'main', logger)
        .and_return(instance)

      expect(described_class.run(logger: logger)).to eq({ 'main' => [] })
    end
  end

  describe '#run' do
    let(:connection) { ApplicationRecord.connection }
    let(:checker) { described_class.new(connection, 'main', logger) }

    def create_deleted_record(model, table, primary_key_value, **attrs)
      Gitlab::Database::SharedModel.using_connection(connection) do
        model.create!(fully_qualified_table_name: table, primary_key_value: primary_key_value, **attrs)
      end
    end

    context 'when there is no backlog' do
      it 'returns an empty array' do
        expect(checker.run).to eq([])
      end
    end

    context 'with a pending backlog across multiple stores' do
      let_it_be(:project) { create(:project) }

      before do
        # Records are inserted oldest-first (so id order matches created_at order, as in production),
        # with consume_after = created_at except where a record is explicitly deferred.

        # public.projects backlog split across the cell-local table and the sharding-key table.
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', 1,
          created_at: 3.hours.ago, consume_after: 3.hours.ago)
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', 2,
          created_at: 1.hour.ago, consume_after: 1.hour.ago)
        create_deleted_record(LooseForeignKeys::ProjectDeletedRecord, 'public.projects', 3,
          project_id: project.id, created_at: 30.minutes.ago, consume_after: 30.minutes.ago)

        # A smaller, younger backlog on a different parent table, including one deferred record
        # (rescheduled into the future) that still counts as pending.
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.users', 10,
          created_at: 15.minutes.ago, consume_after: 15.minutes.ago)
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.users', 11,
          created_at: 10.minutes.ago, consume_after: 1.hour.from_now)
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.users', 12,
          created_at: 5.minutes.ago, consume_after: 5.minutes.ago)

        # Processed records must be excluded from the backlog.
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', 99, status: :processed)
      end

      it 'aggregates the backlog per parent table, ordered by oldest pending age' do
        result = checker.run

        projects, users = result

        expect(result.map { |entry| entry['parent_table'] }).to eq(%w[public.projects public.users])

        expect(projects).to include(
          'parent_table' => 'public.projects',
          'pending_records' => 3,
          'capped' => false,
          'deferred_records' => 0
        )
        expect(projects['oldest_pending_age_seconds']).to be_within(120).of(3.hours.to_i)

        expect(users).to include(
          'parent_table' => 'public.users',
          'pending_records' => 3,
          'capped' => false,
          'deferred_records' => 1
        )
        expect(users['oldest_pending_age_seconds']).to be_within(120).of(15.minutes.to_i)
      end
    end

    context 'when the backlog exceeds PENDING_RECORDS_LIMIT' do
      before do
        stub_const("#{described_class}::PENDING_RECORDS_LIMIT", 2)

        # Oldest first; rows are scanned in (partition, consume_after, id) order.
        create_deleted_record(
          LooseForeignKeys::DeletedRecord, 'public.projects', 1,
          created_at: 3.hours.ago, consume_after: 3.hours.ago
        )
        create_deleted_record(
          LooseForeignKeys::DeletedRecord, 'public.projects', 2,
          created_at: 2.hours.ago, consume_after: 2.hours.ago
        )
        create_deleted_record(
          LooseForeignKeys::DeletedRecord, 'public.projects', 3,
          created_at: 1.hour.ago, consume_after: 1.hour.ago
        )
      end

      it 'clamps the count to the limit, flags it as capped, and keeps the oldest age accurate' do
        projects = checker.run.first

        expect(projects['pending_records']).to eq(2)
        expect(projects['capped']).to be(true)
        expect(projects['oldest_pending_age_seconds']).to be_within(120).of(3.hours.to_i)
      end
    end

    context 'when the backlog of an earlier table exceeds PENDING_RECORDS_LIMIT' do
      before do
        stub_const("#{described_class}::PENDING_RECORDS_LIMIT", 2)

        # public.namespaces sorts before public.projects in the partial index.
        (1..3).each do |primary_key_value|
          create_deleted_record(
            LooseForeignKeys::DeletedRecord, 'public.namespaces', primary_key_value,
            created_at: 1.hour.ago, consume_after: 1.hour.ago
          )
        end
        (1..2).each do |primary_key_value|
          create_deleted_record(
            LooseForeignKeys::DeletedRecord, 'public.projects', primary_key_value,
            created_at: 3.hours.ago, consume_after: 3.hours.ago
          )
        end
      end

      it 'still counts every other table in full' do
        projects, namespaces = checker.run

        expect(projects).to include('parent_table' => 'public.projects', 'pending_records' => 2, 'capped' => false)
        expect(namespaces).to include('parent_table' => 'public.namespaces', 'pending_records' => 2, 'capped' => true)
      end
    end

    context 'when a table spans store partitions' do
      before do
        stub_const("#{described_class}::PENDING_RECORDS_LIMIT", 3)

        (1..2).each do |primary_key_value|
          create_deleted_record(
            LooseForeignKeys::DeletedRecord, 'public.projects', primary_key_value,
            created_at: 1.hour.ago, consume_after: 1.hour.ago
          )
        end

        # Listing the one partition twice stands in for two partitions that each hold 2 rows.
        partition = Gitlab::Database::SharedModel.using_connection(connection) do
          LooseForeignKeys::DeletedRecord.partitioning_strategy.current_partitions.first
        end
        allow(LooseForeignKeys::DeletedRecord.partitioning_strategy)
          .to receive(:current_partitions).and_return([partition, partition])
      end

      it 'sums the partitions and flags a sum past the limit as capped' do
        expect(checker.run.first).to include('pending_records' => 3, 'capped' => true)
      end
    end

    context 'when a table passes PENDING_RECORDS_LIMIT before its last partition' do
      before do
        stub_const("#{described_class}::PENDING_RECORDS_LIMIT", 1)

        (1..2).each do |primary_key_value|
          create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', primary_key_value)
        end

        # Listing the one partition twice stands in for two partitions; the first already passes the limit.
        partition = Gitlab::Database::SharedModel.using_connection(connection) do
          LooseForeignKeys::DeletedRecord.partitioning_strategy.current_partitions.first
        end
        allow(LooseForeignKeys::DeletedRecord.partitioning_strategy)
          .to receive(:current_partitions).and_return([partition, partition])
      end

      it 'does not count the table in the later partitions' do
        expect(checker).to receive(:capped_count)
          .with(LooseForeignKeys::DeletedRecord, an_instance_of(Integer), 'public.projects')
          .once.and_call_original

        expect(checker.run.first).to include('pending_records' => 1, 'capped' => true)
      end
    end

    context 'when a deferred backlog exceeds PENDING_RECORDS_LIMIT' do
      before do
        stub_const("#{described_class}::PENDING_RECORDS_LIMIT", 2)

        (1..3).each do |primary_key_value|
          create_deleted_record(
            LooseForeignKeys::DeletedRecord, 'public.projects', primary_key_value,
            created_at: 1.hour.ago, consume_after: 1.hour.from_now
          )
        end
      end

      it 'clamps the deferred count to the limit as well' do
        projects = checker.run.first

        expect(projects).to include('pending_records' => 2, 'capped' => true, 'deferred_records' => 2)
      end
    end

    context 'when the capped scan stops before the deferred records' do
      before do
        stub_const("#{described_class}::PENDING_RECORDS_LIMIT", 2)

        (1..3).each do |primary_key_value|
          create_deleted_record(
            LooseForeignKeys::DeletedRecord, 'public.projects', primary_key_value,
            created_at: 2.hours.ago, consume_after: 2.hours.ago
          )
        end
        create_deleted_record(
          LooseForeignKeys::DeletedRecord, 'public.projects', 4,
          created_at: 1.hour.ago, consume_after: 1.hour.from_now
        )
      end

      it 'reports only the deferred records the scan read, as a lower bound' do
        projects = checker.run.first

        expect(projects).to include('pending_records' => 2, 'capped' => true, 'deferred_records' => 0)
      end
    end

    context 'when a parent table has fewer than MIN_PENDING_RECORDS pending rows' do
      before do
        stub_const("#{described_class}::MIN_PENDING_RECORDS", 2)

        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', 1)
      end

      it 'omits the table from the results' do
        expect(checker.run).to eq([])
      end
    end

    context 'when a store scan exceeds the statement timeout' do
      before do
        allow(checker).to receive(:capped_counts).and_raise(ActiveRecord::QueryCanceled)
      end

      it 'skips the store, tracks the error, and does not fail the whole check' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(instance_of(ActiveRecord::QueryCanceled), hash_including(:database, :store))
          .at_least(:once)

        expect(checker.run).to eq([])
      end
    end

    context 'when one table count exceeds the statement timeout' do
      before do
        # public.namespaces sorts before public.projects, so the timeout hits the first table counted.
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.namespaces', 1)
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', 1)

        allow(checker).to receive(:capped_count).and_wrap_original do |method, model, partition_value, table_name|
          raise ActiveRecord::QueryCanceled if table_name == 'public.namespaces'

          method.call(model, partition_value, table_name)
        end
      end

      it 'skips only that table, tracks the error, and counts the other tables' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(
            instance_of(ActiveRecord::QueryCanceled),
            hash_including(parent_table: 'public.namespaces', partition: an_instance_of(Integer))
          )

        expect(checker.run).to contain_exactly(include('parent_table' => 'public.projects', 'pending_records' => 1))
      end
    end

    context 'when one partition listing exceeds the statement timeout' do
      before do
        create_deleted_record(LooseForeignKeys::DeletedRecord, 'public.projects', 1)

        # Listing the one partition twice stands in for two partitions; the first listing times out.
        partition = Gitlab::Database::SharedModel.using_connection(connection) do
          LooseForeignKeys::DeletedRecord.partitioning_strategy.current_partitions.first
        end
        allow(LooseForeignKeys::DeletedRecord.partitioning_strategy)
          .to receive(:current_partitions).and_return([partition, partition])

        listings = 0
        allow(checker).to receive(:pending_tables).and_wrap_original do |method, model, partition_value|
          if model == LooseForeignKeys::DeletedRecord
            listings += 1
            raise ActiveRecord::QueryCanceled if listings == 1
          end

          method.call(model, partition_value)
        end
      end

      it 'skips only that partition, tracks the error, and counts the other partitions' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(
            instance_of(ActiveRecord::QueryCanceled),
            hash_including(parent_table: nil, partition: an_instance_of(Integer))
          )

        expect(checker.run).to contain_exactly(include('parent_table' => 'public.projects', 'pending_records' => 1))
      end
    end

    context 'when the oldest-age lookup exceeds the statement timeout' do
      before do
        # The count succeeds and reports a backlog for public.projects...
        allow(checker).to receive(:capped_counts).and_return([['public.projects', 3, 0]], [], [], [], [])
        # ...but the head-of-queue created_at lookup times out.
        allow(LooseForeignKeys::DeletedRecord).to receive(:status_pending).and_raise(ActiveRecord::QueryCanceled)
      end

      it 'reports the table with an unknown (zero) age, tracks the error, and does not fail' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(instance_of(ActiveRecord::QueryCanceled), hash_including(parent_table: 'public.projects'))

        projects = checker.run.first

        expect(projects).to include('parent_table' => 'public.projects', 'pending_records' => 3,
          'oldest_pending_age_seconds' => 0)
      end
    end
  end
end
