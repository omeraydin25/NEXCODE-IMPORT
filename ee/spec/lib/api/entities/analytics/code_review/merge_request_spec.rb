# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::API::Entities::Analytics::CodeReview::MergeRequest, feature_category: :code_review_workflow do
  subject(:entity_representation) { described_class.new(merge_request).as_json }

  let(:merge_request) do
    create(:merge_request, :with_productivity_metrics,
      milestone: milestone,
      source_project: project,
      metrics_data: { first_comment_at: 1.day.ago, merged_at: 1.hour.ago }
    )
  end

  let(:project) { create :project, :repository }
  let(:milestone) { create(:milestone, project: project) }
  let!(:note) { create(:note_on_merge_request, project: project, noteable: merge_request) }

  it 'exposes mr attributes' do
    expect(entity_representation).to include(
      {
        id: merge_request.id,
        iid: merge_request.iid,
        title: merge_request.title,
        created_at: merge_request.created_at,
        notes_count: 1,
        review_time: 23,
        diff_stats: {
          additions: 118,
          deletions: 9,
          total: 127,
          commits_count: 29
        }
      }
    )
    expect(entity_representation[:milestone][:title]).to eq milestone.title
    expect(entity_representation[:author][:id]).to eq merge_request.author.id
  end

  describe 'diff_stats' do
    subject(:diff_stats) { entity_representation[:diff_stats] }

    let(:merge_request_diff) { merge_request.merge_request_diff }

    it 'counts lines from the diff stats without building the diff collection' do
      expect(merge_request).not_to receive(:diffs)

      expect(diff_stats).to include(additions: 118, deletions: 9)
    end

    context 'when the diff stats are cached', :use_clean_rails_memory_store_caching do
      before do
        merge_request.diffs.write_cache
      end

      it 'does not call Gitaly' do
        expect(merge_request_diff).not_to receive(:diff_stats)

        expect(diff_stats).to include(additions: 118, deletions: 9)
      end
    end

    context 'when the diff stats are empty' do
      before do
        allow(merge_request_diff).to receive(:diff_stats).and_return(Gitlab::Git::DiffStatsCollection.new([]))
      end

      it 'counts lines from the diff files' do
        expect(diff_stats).to include(additions: 118, deletions: 9)
      end
    end

    context 'when the merge request has no merge base' do
      let(:merge_request) { create(:merge_request, source_project: project, source_branch: 'orphaned-branch') }

      it 'counts lines from the diff files' do
        expect(merge_request).to receive(:diffs).once.and_call_original

        expect(diff_stats).to include(additions: 2, deletions: 0)
      end
    end
  end
end
