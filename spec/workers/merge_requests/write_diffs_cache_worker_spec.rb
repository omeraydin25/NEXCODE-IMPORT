# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::WriteDiffsCacheWorker, feature_category: :code_review_workflow do
  let_it_be(:merge_request) { create(:merge_request) }

  describe '#perform' do
    let(:job_args) { [merge_request.id] }

    subject(:perform) { described_class.new.perform(*job_args) }

    it 'does nothing', :aggregate_failures do
      expect(MergeRequest).not_to receive(:find_by_id)

      expect(perform).to be_nil
    end

    it 'does not query the database' do
      expect { perform }.not_to exceed_query_limit(0)
    end

    context 'when the merge request does not exist' do
      let(:job_args) { [non_existing_record_id] }

      it 'does nothing' do
        expect(perform).to be_nil
      end
    end

    it_behaves_like 'an idempotent worker'
  end
end
