# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequestReviewer, feature_category: :code_review_workflow do
  let(:reviewer) { create(:user) }
  let(:merge_request) { create(:merge_request) }

  subject { merge_request.merge_request_reviewers.build(reviewer: reviewer) }

  it_behaves_like 'having unique enum values'

  describe 'associations' do
    it { is_expected.to belong_to(:merge_request).class_name('MergeRequest') }
    it { is_expected.to belong_to(:reviewer).class_name('User').inverse_of(:merge_request_reviewers) }
    it { is_expected.to belong_to(:project) }
  end

  describe 'scopes' do
    let_it_be(:merge_request) { create(:merge_request) }
    let_it_be(:first_reviewer) { create(:merge_request_reviewer, merge_request: merge_request) }
    let_it_be(:second_reviewer) { create(:merge_request_reviewer, merge_request: merge_request) }

    describe '.not_for_users' do
      it 'returns the reviewers of all other users' do
        expect(described_class.not_for_users([first_reviewer.user_id])).to contain_exactly(second_reviewer)
      end

      it 'returns every reviewer for an empty list' do
        expect(described_class.not_for_users([])).to contain_exactly(first_reviewer, second_reviewer)
      end
    end

    describe '.not_in_state' do
      let_it_be(:approved_reviewer) { create(:merge_request_reviewer, merge_request: merge_request, state: :approved) }

      it 'returns the reviewers in any other state' do
        expect(described_class.not_in_state(:approved)).to contain_exactly(first_reviewer, second_reviewer)
      end
    end
  end
end
