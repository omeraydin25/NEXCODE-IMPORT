# frozen_string_literal: true

require 'spec_helper'
require File.expand_path('ee/elastic/migrate/20260928120003_backfill_merge_request_statuses_in_vulnerabilities.rb')

RSpec.describe BackfillMergeRequestStatusesInVulnerabilities, :elastic, feature_category: :vulnerability_management do
  let(:version) { 20260928120003 }
  let(:migration) { described_class.new(version) }

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
    set_elasticsearch_migration_to(version, including: false)
  end

  def create_link(read)
    create(:vulnerabilities_merge_request_link, vulnerability: read.vulnerability,
      merge_request: create(:merge_request, :skip_diff_creation))
  end

  describe 'migration_options' do
    it 'has migration options set', :aggregate_failures do
      expect(migration).to be_batched
      expect(migration.throttle_delay).to eq(15.seconds)
      expect(migration.batch_size).to eq(10_000)
    end
  end

  describe '.migrate' do
    let_it_be(:linked_reads) { create_list(:vulnerability_read, 2) }
    let_it_be(:unlinked_read) { create(:vulnerability_read) }

    subject(:migrate) { migration.migrate }

    before_all do
      linked_reads.each { |read| create_link(read) }
      # A second link on the same vulnerability must not track its read twice.
      create_link(linked_reads.first)
    end

    # migrate persists current_id to the migrations index, which outlives the example.
    before do
      migration.set_migration_state(current_id: 0)
    end

    it_behaves_like 'it syncs vulnerabilities with ES', -> { linked_reads.map(&:id) }, :migrate

    it 'resumes after the last processed vulnerability on the next run' do
      allow(migration).to receive_messages(batch_size: 1, limit_per_iteration: 1)
      vulnerability_ids = linked_reads.map(&:vulnerability_id).sort

      migration.migrate
      expect(migration.migration_state[:current_id]).to eq(vulnerability_ids.first)
      expect(migration).not_to be_completed

      migration.migrate
      expect(migration.migration_state[:current_id]).to eq(vulnerability_ids.last)
      expect(migration).to be_completed
    end
  end

  context 'with an orphaned read' do
    let_it_be(:read) { create(:vulnerability_read) }
    let_it_be(:orphaned_read) do
      create(:vulnerability_read).tap { |read| read.update_column(:project_id, non_existing_record_id) }
    end

    describe '#referenceable_documents' do
      it 'drops reads whose project is gone' do
        expect(migration.referenceable_documents([read, orphaned_read])).to contain_exactly(read)
      end

      it 'logs how many were skipped' do
        expect(migration).to receive(:log).with('Skipped vulnerability reads with no project', count: 1,
          project_ids: [non_existing_record_id])

        migration.referenceable_documents([read, orphaned_read])
      end

      it 'does not log when every read is referenceable' do
        expect(migration).not_to receive(:log)

        expect(migration.referenceable_documents([read])).to contain_exactly(read)
      end
    end

    describe '.migrate' do
      before_all do
        create_link(read)
        create_link(orphaned_read)
      end

      before do
        migration.set_migration_state(current_id: 0)
      end

      it 'does not raise and advances the cursor past the orphan' do
        expect { migration.migrate }.not_to raise_error

        expect(migration.migration_state[:current_id]).to eq([read, orphaned_read].map(&:vulnerability_id).max)
      end

      it 'still tracks the referenceable reads sharing the batch' do
        tracked_reads = []
        allow(::Elastic::ProcessInitialBookkeepingService).to receive(:track!) { |*reads| tracked_reads.concat(reads) }

        migration.migrate

        expect(tracked_reads).to include(read)
        expect(tracked_reads).not_to include(orphaned_read)
      end
    end
  end

  describe '.completed?' do
    context 'when there are linked vulnerability reads to process' do
      let_it_be(:linked_read) { create(:vulnerability_read) }

      before_all do
        create_link(linked_read)
      end

      it 'returns false' do
        expect(migration).not_to be_completed
      end

      context 'when they have all been processed' do
        before do
          migration.set_migration_state(current_id: linked_read.vulnerability_id)
        end

        it 'returns true' do
          expect(migration).to be_completed
        end
      end
    end

    context 'when no vulnerability reads have merge request links' do
      let_it_be(:unlinked_read) { create(:vulnerability_read) }

      it 'returns true' do
        expect(migration).to be_completed
      end
    end
  end
end
