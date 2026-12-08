# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.mergeRequest.linkedWorkItems rate limit', :clean_gitlab_redis_rate_limiting,
  feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:tracker_project) { create(:project, :public, :repository, :with_jira_integration) }
  let_it_be(:tracker_merge_request) { create(:merge_request, :simple, source_project: tracker_project) }
  let_it_be(:project) { create(:project, :public, :repository) }
  let_it_be(:merge_request) { create(:merge_request, :simple, source_project: project) }

  let(:throttled_message) { 'This endpoint has been requested too many times. Try again later.' }

  def linked_work_items(target_merge_request, as: nil)
    query = graphql_query_for('mergeRequest', { 'id' => global_id_of(target_merge_request) },
      'linkedWorkItems { linkType }')

    post_graphql(query, current_user: as)
  end

  before do
    stub_application_setting(merge_request_closes_issues_request_limit: 1)
  end

  context 'when signed in' do
    it 'throttles the user over the limit' do
      linked_work_items(tracker_merge_request, as: user)

      expect(graphql_errors).to be_nil

      linked_work_items(tracker_merge_request, as: user)

      expect_graphql_errors_to_include(throttled_message)
    end

    it 'counts against the user' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(anything, user, :merge_request_closes_issues, scope: { user: user })
        .and_call_original

      linked_work_items(tracker_merge_request, as: user)
    end

    it 'shares the limit with the REST closes_issues endpoint' do
      get api("/projects/#{tracker_project.id}/merge_requests/#{tracker_merge_request.iid}/closes_issues", user)

      linked_work_items(tracker_merge_request, as: user)

      expect_graphql_errors_to_include(throttled_message)
    end
  end

  context 'when anonymous' do
    it 'counts against the IP address' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(anything, nil, :merge_request_closes_issues, scope: { ip: '127.0.0.1' })
        .and_call_original

      linked_work_items(tracker_merge_request)
    end

    it 'throttles the IP address over the limit' do
      2.times { linked_work_items(tracker_merge_request) }

      expect_graphql_errors_to_include(throttled_message)
    end
  end

  context 'when the project has no external issue tracker' do
    it 'does not count the requests' do
      expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
        .with(anything, anything, :merge_request_closes_issues, anything)

      2.times { linked_work_items(merge_request, as: user) }

      expect(graphql_errors).to be_nil
    end
  end

  context 'when merge_request_closes_issues_rate_limit is disabled' do
    before do
      stub_feature_flags(merge_request_closes_issues_rate_limit: false)
    end

    it 'does not throttle' do
      2.times { linked_work_items(tracker_merge_request, as: user) }

      expect(graphql_errors).to be_nil
    end
  end
end
