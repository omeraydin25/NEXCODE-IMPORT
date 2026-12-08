# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::CoverageCheckPassedCloudEvent, feature_category: :code_review_workflow do
  let_it_be(:merge_request) { create(:merge_request) }

  describe '.build' do
    let(:event) { described_class.build(merge_request: merge_request) }

    it_behaves_like 'a merge request base cloud event'

    it 'sets event_type to :coverage_check_passed' do
      expect(event.event_type).to eq(:coverage_check_passed)
    end

    it 'has no user' do
      expect(event.data).not_to include(:gitlab_user_id, :gitlab_user_username)
    end
  end

  it_behaves_like 'a cloud event with schema',
    valid_data: { merge_request_id: 1, merge_request_iid: 10, project_id: 100 },
    missing_required: %i[merge_request_id merge_request_iid project_id],
    invalid_types: {
      merge_request_id: 'not_an_integer',
      merge_request_iid: 'not_an_integer',
      project_id: 'not_an_integer'
    }
end
