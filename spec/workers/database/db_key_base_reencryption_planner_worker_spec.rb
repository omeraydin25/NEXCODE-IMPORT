# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Database::DbKeyBaseReencryptionPlannerWorker, feature_category: :cell do
  using RSpec::Parameterized::TableSyntax
  include DbKeyBaseHelpers

  let(:worker) { described_class.new }
  let(:operation_class) { Gitlab::Database::BackgroundOperation::WorkerCellLocal }
  let(:registry_tables) { Gitlab::Encryption::DbKeyBaseRotation::Registry.tables }
  let(:file_table_names) { %w[terraform_state_versions ci_pipeline_artifacts] }
  let(:operation_table_names) do
    registry_tables.map(&:name).reject { |name| name == 'p_ci_builds' } + file_table_names
  end

  # Read before any example stubs the keys
  let!(:old_key) { Settings.db_key_base_keys.last }
  let(:new_key) { SecureRandom.hex(64) }

  def current_rotation_id
    Gitlab::BackgroundOperation::ReencryptDbKeyBase.current_rotation_id
  end

  def operations(table_name = nil)
    Gitlab::Database.database_base_models.values.map(&:connection).uniq.flat_map do |connection|
      Gitlab::Database::SharedModel.using_connection(connection) do
        scope = operation_class.order(:id)
        scope = scope.where(table_name: table_name) if table_name
        scope.to_a
      end
    end
  end

  def finish_operations(table_name)
    _, connection = operation_class.table_connection_info(table_name)

    Gitlab::Database::SharedModel.using_connection(connection) do
      operation_class.where(table_name: table_name).find_each(&:finish!)
    end
  end

  def fail_operations(table_name)
    _, connection = operation_class.table_connection_info(table_name)

    Gitlab::Database::SharedModel.using_connection(connection) do
      operation_class.where(table_name: table_name).find_each { |operation| operation.execute! && operation.failure! }
    end
  end

  def transition_operations(table_name, event)
    _, connection = operation_class.table_connection_info(table_name)

    Gitlab::Database::SharedModel.using_connection(connection) do
      operation_class.where(table_name: table_name).find_each { |operation| operation.public_send(:"#{event}!") }
    end
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [%w[web_hooks]] }

    before do
      stub_db_key_base_keys(old_key, new_key)
    end

    it 'enqueues one operation' do
      perform_idempotent_work

      expect(operations('web_hooks').size).to eq(1)
    end
  end

  it 'deduplicates until executed' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
  end

  describe '.tables' do
    it 'is every table except p_ci_builds, and the tables with encrypted files' do
      expect(described_class.tables.map(&:name)).to match_array(operation_table_names)
    end

    it 'has the tables with encrypted files when given' do
      expect(described_class.tables(%w[ci_pipeline_artifacts web_hooks]).map(&:name))
        .to eq(%w[web_hooks ci_pipeline_artifacts])
    end

    it 'only has the given tables' do
      expect(described_class.tables(%w[web_hooks ci_variables]).map(&:name)).to eq(%w[ci_variables web_hooks])
    end

    it 'raises for a table without encrypted columns or files' do
      expect { described_class.tables(%w[web_hooks unknown_table]) }
        .to raise_error(ArgumentError, 'No column or file encrypted with db_key_base in unknown_table')
    end

    it 'raises for p_ci_builds' do
      expect { described_class.tables(%w[web_hooks p_ci_builds]) }
        .to raise_error(ArgumentError, 'p_ci_builds is not re-encrypted: its tokens age out')
    end
  end

  describe '#perform' do
    context 'with two keys' do
      before do
        stub_db_key_base_keys(old_key, new_key)
        stub_const("#{described_class}::MAX_UNFINISHED_OPERATIONS", operation_table_names.size)
      end

      it 'enqueues one operation per table except p_ci_builds', :aggregate_failures do
        worker.perform

        expect(operations.map(&:table_name)).to match_array(operation_table_names)
        expect(operations).to all(have_attributes(job_arguments: [current_rotation_id], status_name: :queued))
      end

      it 'enqueues sensitive tables first, then tables with tokens, and huge tables last', :aggregate_failures do
        worker.perform
        names = operations.sort_by(&:created_at).map(&:table_name)

        expect(names.first(described_class::FIRST_TABLES.size)).to eq(described_class::FIRST_TABLES)
        expect(names.last(described_class::LAST_TABLES.size)).to eq(described_class::LAST_TABLES)
        expect(names.index('deploy_tokens')).to be < names.index('chat_names')
        expect(names.index('web_hooks')).to be < names.index('terraform_state_versions')
        expect(names.index('terraform_state_versions')).to be < names.index('ci_pipeline_artifacts')
      end

      it 'enqueues each table with the class for its key column' do
        worker.perform

        expect(operations.to_h { |operation| [operation.table_name, operation.job_class_name] }).to include(
          'web_hooks' => 'ReencryptDbKeyBase',
          'project_settings' => 'ReencryptDbKeyBaseByProjectId',
          'atlassian_identities' => 'ReencryptDbKeyBaseByUserId',
          'terraform_state_versions' => 'ReencryptDbKeyBaseFiles',
          'ci_pipeline_artifacts' => 'ReencryptDbKeyBaseFiles'
        )
      end

      it 'only enqueues the given tables' do
        worker.perform(%w[web_hooks ci_variables])

        expect(operations.map(&:table_name)).to contain_exactly('web_hooks', 'ci_variables')
      end

      it 'does not enqueue a table twice' do
        2.times { worker.perform(%w[web_hooks]) }

        expect(operations('web_hooks').size).to eq(1)
      end

      it 'skips a table whose operation finished for this rotation' do
        worker.perform(%w[web_hooks])
        finish_operations('web_hooks')

        expect { worker.perform(%w[web_hooks]) }.not_to change { operations('web_hooks').size }
      end

      it 'enqueues a table again after its operation failed' do
        worker.perform(%w[web_hooks])
        fail_operations('web_hooks')

        expect { worker.perform(%w[web_hooks]) }.to change { operations('web_hooks').size }.by(1)
      end

      where(:event, :status) do
        :execute | 'active'
        :hold    | 'paused'
        :stop    | 'stopped'
      end

      with_them do
        it 'does not enqueue a table whose operation is in that status' do
          worker.perform(%w[web_hooks])
          transition_operations('web_hooks', event)

          expect { worker.perform(%w[web_hooks]) }.not_to change { operations('web_hooks').size }
        end
      end

      context 'with more tables than unfinished operations allowed' do
        # Tables of the main database, whose operations share its slots
        let(:table_names) { %w[application_settings integrations web_hooks] }

        before do
          stub_const("#{described_class}::MAX_UNFINISHED_OPERATIONS", 2)
        end

        it 'enqueues the first tables and reschedules itself for the others', :aggregate_failures do
          expect(described_class).to receive(:perform_in).with(described_class::RESCHEDULE_DELAY, table_names)

          worker.perform(table_names)

          expect(operations.map(&:table_name)).to contain_exactly('application_settings', 'integrations')
        end

        it 'counts the unfinished operations of tables it was not given', :aggregate_failures do
          worker.perform(table_names.first(2))

          expect(described_class).to receive(:perform_in).with(described_class::RESCHEDULE_DELAY, %w[web_hooks])

          worker.perform(%w[web_hooks])

          expect(operations('web_hooks')).to be_empty
        end

        it 'counts the unfinished operations of tables with encrypted files', :aggregate_failures do
          worker.perform(%w[application_settings terraform_state_versions])

          expect(described_class).to receive(:perform_in).with(described_class::RESCHEDULE_DELAY, %w[web_hooks])

          worker.perform(%w[web_hooks])

          expect(operations('web_hooks')).to be_empty
        end

        it 'counts paused operations', :aggregate_failures do
          worker.perform(table_names.first(2))
          transition_operations('application_settings', :hold)
          transition_operations('integrations', :hold)

          expect(described_class).to receive(:perform_in).with(described_class::RESCHEDULE_DELAY, %w[web_hooks])

          worker.perform(%w[web_hooks])

          expect(operations('web_hooks')).to be_empty
        end

        it 'gives each database its own slots', :aggregate_failures do
          skip_if_shared_database(:ci)

          expect(described_class).to receive(:perform_in)
            .with(described_class::RESCHEDULE_DELAY, [*table_names, 'ci_variables'])

          worker.perform([*table_names, 'ci_variables'])

          expect(operations.map(&:table_name))
            .to contain_exactly('application_settings', 'integrations', 'ci_variables')
        end

        it 'enqueues the others once operations finish', :aggregate_failures do
          allow(described_class).to receive(:perform_in)
          worker.perform(table_names)
          finish_operations('application_settings')

          expect(described_class).not_to receive(:perform_in)

          worker.perform(table_names)

          expect(operations.map(&:table_name)).to contain_exactly('application_settings', 'integrations', 'web_hooks')
        end
      end

      context 'with a new rotation' do
        let(:newer_key) { SecureRandom.hex(64) }

        it 'enqueues a table whose operation finished for the previous rotation', :aggregate_failures do
          hook = create(:project_hook)
          worker.perform(%w[web_hooks])
          finish_operations('web_hooks')

          stub_db_key_base_keys(old_key, new_key, newer_key)
          worker.perform(%w[web_hooks])

          new_operation = operations('web_hooks').last
          expect(new_operation.job_arguments).to eq([current_rotation_id])
          expect(new_operation.min_cursor).to eq([hook.id])
        end
      end
    end

    context 'with a single key' do
      before do
        stub_db_key_base_keys(old_key)
      end

      it 'does nothing' do
        expect(operation_class).not_to receive(:enqueue)
        expect(described_class).not_to receive(:perform_in)

        worker.perform
      end
    end

    context 'when another run holds the lease' do
      include ExclusiveLeaseHelpers

      before do
        stub_db_key_base_keys(old_key, new_key)
        stub_exclusive_lease_taken(described_class.name.underscore, timeout: described_class::LEASE_TIMEOUT)
      end

      it 'enqueues nothing and reschedules itself' do
        expect(operation_class).not_to receive(:enqueue)
        expect(described_class).to receive(:perform_in).with(described_class::RESCHEDULE_DELAY, %w[web_hooks])

        worker.perform(%w[web_hooks])
      end
    end

    context 'when the database is read-only' do
      before do
        stub_db_key_base_keys(old_key, new_key)
        allow(Gitlab::Database).to receive(:read_only?).and_return(true)
      end

      it 'does nothing' do
        expect(operation_class).not_to receive(:enqueue)
        expect(described_class).not_to receive(:perform_in)

        worker.perform
      end
    end
  end
end
