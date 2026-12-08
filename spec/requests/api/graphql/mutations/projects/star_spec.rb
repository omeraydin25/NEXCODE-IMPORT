# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'StarProject', feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :public) }
  let_it_be(:current_user) { create(:user, developer_of: project) }

  let(:input) { { project_id: project.to_global_id.to_s, starred: true } }
  let(:mutation) { graphql_mutation(:star_project, input, 'count errors') }
  let(:count_mutation) { graphql_mutation(:star_project, input, 'count') }

  it 'stars the project' do
    expect { post_graphql_mutation(mutation, current_user: current_user) }
      .to change { current_user.starred?(project) }.from(false).to(true)
  end

  it_behaves_like 'rate limited endpoint', rate_limit_key: :project_star, graphql: true do
    def request
      post_graphql_mutation(count_mutation, current_user: current_user)
    end

    def request_with_second_scope
      post_graphql_mutation(count_mutation, current_user: create(:user, developer_of: project))
    end
  end

  context 'when the project_star_rate_limit feature flag is disabled' do
    before do
      stub_feature_flags(project_star_rate_limit: false)
    end

    it 'counts the request in log mode', :clean_gitlab_redis_rate_limiting do
      rate_limit_state = []
      allow(Gitlab::Instrumentation::RateLimitState)
        .to receive(:track).and_wrap_original do |original, *args|
        original.call(*args)
        rate_limit_state = Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, [])
      end

      post_graphql_mutation(count_mutation, current_user: current_user)

      expect(rate_limit_state).to include('applimiter_project_star:limit_project_stars_by_user_log:allow')
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :star_project do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:mutation) { graphql_mutation(:star_project, input, 'count') }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end
end
