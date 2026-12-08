# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::RecommendReviewers::ReviewerWorkload,
  feature_category: :code_review_workflow do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  subject(:workload) { described_class.new([user]) }

  before_all do
    %i[unreviewed reviewed approved requested_changes].each do |state|
      create(:merge_request, source_project: project, target_project: project, source_branch: "#{state}-branch") do |mr|
        mr.merge_request_reviewers.create!(reviewer: user, state: state)
      end
    end
  end

  describe '#pending_reviews' do
    it 'counts the open review requests without a response' do
      expect(workload.pending_reviews(user)).to eq(1)
    end
  end

  describe '#recent_reviews' do
    it 'counts review requests from the last week whatever the merge request state' do
      [1.day.ago, 6.days.ago, 8.days.ago].each do |created_at|
        merged = create(:merge_request, :merged, :unique_branches, source_project: project, target_project: project)
        create(:merge_request_reviewer, merge_request: merged, reviewer: user, created_at: created_at)
      end

      # The 4 open review requests from before_all plus the 2 merged ones inside the window.
      expect(workload.recent_reviews(user)).to eq(6)
    end

    it 'is 0 for a user without review requests' do
      other_user = create(:user)

      expect(described_class.new([other_user]).recent_reviews(other_user)).to eq(0)
    end
  end

  describe '#responded_reviews_weights' do
    it 'weights the responded reviews at half' do
      expect(workload.responded_reviews_weights([user.id])).to eq(user.id => 2)
    end

    it 'reuses the counts of #pending_reviews' do
      workload.pending_reviews(user)

      expect { workload.responded_reviews_weights([user.id]) }.not_to exceed_query_limit(0)
    end
  end
end
