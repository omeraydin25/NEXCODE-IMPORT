# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ExportCsv::KeysetCollection, feature_category: :team_planning do
  let_it_be(:project) { create(:project) }
  let_it_be(:old_issue) { create(:issue, project: project, created_at: 3.days.ago) }
  let_it_be(:twin_issue_a) { create(:issue, project: project, created_at: 2.days.ago) }
  let_it_be(:twin_issue_b) { create(:issue, project: project, created_at: twin_issue_a.created_at) }
  let_it_be(:new_issue) { create(:issue, project: project, created_at: 1.day.ago) }

  subject(:collection) { described_class.new(project.issues, associations_to_preload: [:author]) }

  def yielded_records
    collection.to_enum(:each).to_a
  end

  describe '#each' do
    it 'yields every record ordered by created_at with id as tie-breaker' do
      expect(yielded_records).to eq([old_issue, twin_issue_a, twin_issue_b, new_issue])
    end

    it 'preloads the given associations' do
      expect(yielded_records).to all(satisfy { |record| record.association(:author).loaded? })
    end

    context 'when the collection spans multiple batches' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
      end

      it 'yields every record exactly once in order' do
        expect(yielded_records).to eq([old_issue, twin_issue_a, twin_issue_b, new_issue])
      end
    end

    context 'with an on_batch_loaded callback' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
      end

      it 'invokes the callback once per batch with that batch of records' do
        batches = []
        collection = described_class.new(project.issues, on_batch_loaded: ->(records) { batches << records })

        collection.to_enum(:each).to_a

        expect(batches.size).to eq(2)
        expect(batches.flatten).to eq([old_issue, twin_issue_a, twin_issue_b, new_issue])
      end
    end
  end

  describe '#count' do
    def count_queries
      ActiveRecord::QueryRecorder.new { yield }.log.grep(/COUNT\(/i)
    end

    def issue_queries
      ActiveRecord::QueryRecorder.new { yield }.log.grep(/FROM "issues"/)
    end

    before do
      allow(Issue).to receive(:nullable_column?).and_call_original
      allow(Issue).to receive(:nullable_column?).with('created_at').and_return(false)
    end

    context 'when created_at is nullable' do
      before do
        allow(Issue).to receive(:nullable_column?).with('created_at').and_return(true)
      end

      it 'returns the count from a single count query', :aggregate_failures do
        queries = issue_queries { expect(collection.count).to eq(4) }

        expect(queries.size).to eq(1)
        expect(queries.first).to match(/COUNT\(/i)
      end
    end

    it 'returns the relation count' do
      expect(collection.count).to eq(4)
    end

    it 'never issues a count over the whole relation' do
      queries = count_queries { collection.count }

      expect(queries).to be_empty
    end

    it 'loads only the cursor columns' do
      queries = issue_queries { collection.count }

      expect(queries).to be_present
      expect(queries).to all(include('"issues"."created_at", "issues"."id"'))
    end

    context 'when the collection spans multiple batches' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
      end

      it 'returns the exact count' do
        expect(collection.count).to eq(4)
      end

      it 'bounds every statement with a limit' do
        queries = issue_queries { collection.count }

        expect(queries).to be_present
        expect(queries).to all(match(/LIMIT 2\b/))
      end

      it 'walks the keyset in order with two full batches and one empty terminal batch', :aggregate_failures do
        queries = issue_queries { collection.count }

        expect(queries.size).to eq(3)
        expect(queries).to all(include('ORDER BY "issues"."created_at" ASC, "issues"."id" ASC'))
      end
    end

    context 'when created_at has a validated NOT NULL check constraint' do
      before do
        allow(Issue).to receive(:nullable_column?).with('created_at').and_call_original
        ApplicationRecord.connection.execute(
          'ALTER TABLE issues ADD CONSTRAINT tmp_check_created_at_not_null CHECK (created_at IS NOT NULL)'
        )
        Issue.clear_constraints_cache!
      end

      after do
        Issue.clear_constraints_cache!
      end

      it 'takes the batched path without a count query', :aggregate_failures do
        expect(Issue.nullable_column?('created_at')).to be(false)
        expect(count_queries { expect(collection.count).to eq(4) }).to be_empty
      end
    end

    context 'when created_at is nullable and some records have no created_at' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
        allow(Issue).to receive(:nullable_column?).with('created_at').and_return(true)
        Issue.where(id: [twin_issue_a.id, new_issue.id]).update_all(created_at: nil)
      end

      it 'counts the same records #each yields' do
        expect(collection.count).to eq(4)
        expect(yielded_records.size).to eq(4)
      end
    end

    context 'when the relation is empty' do
      it 'returns zero' do
        expect(described_class.new(project.issues.none).count).to eq(0)
        expect(described_class.new(project.issues.where(id: non_existing_record_id)).count).to eq(0)
      end
    end

    context 'when the relation is filtered' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 2)
      end

      it 'counts only matching records' do
        filtered = described_class.new(project.issues.where(id: [old_issue.id, twin_issue_b.id, new_issue.id]))

        expect(filtered.count).to eq(3)
      end
    end
  end
end
