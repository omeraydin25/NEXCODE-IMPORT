# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Subscription usage request limit', :saas_gitlab_com_subscriptions,
  feature_category: :consumables_cost_management do
  include GraphqlHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:root_group) { create(:group, owners: owner) }

  let(:request_limit) { GitlabSubscriptions::UsageRequestLimitable::MAX_FIELDS_PER_REQUEST }
  let(:request_limit_error) { GitlabSubscriptions::UsageRequestLimitable::REQUEST_LIMIT_ERROR }
  let(:log_message) { 'Subscription usage request limit exceeded' }
  let(:graphql_url) { ::Gitlab::Routing.url_helpers.subscription_portal_graphql_url }
  let(:alias_count) { request_limit + 1 }
  let(:usage_field) { "subscriptionUsage(namespacePath: \"#{root_group.full_path}\") { lastEventTransactionAt }" }

  let(:query) do
    aliases = Array.new(alias_count) { |index| "usage#{index}: #{usage_field}" }

    "{ #{aliases.join("\n")} }"
  end

  let(:cdot_response) do
    { data: { subscription: { gitlabCreditsUsage: { lastEventTransactionAt: '2025-10-01T16:19:59Z' } } } }
  end

  before do
    allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
    stub_feature_flags(enforce_subscription_usage_rate_limits: false)
    stub_request(:post, graphql_url).to_return(
      status: 200,
      body: cdot_response.to_json,
      headers: { 'Content-Type' => 'application/json' }
    )
  end

  def expect_request_limit_logged(class_name, field_count:, throttled:)
    expect(Gitlab::AppJsonLogger).to have_received(:info).with(
      Labkit::Fields::CLASS_NAME => class_name,
      Labkit::Fields::GL_USER_ID => owner.id,
      Labkit::Fields::GL_ROOT_NAMESPACE_ID => root_group.id,
      Labkit::Fields::LOG_MESSAGE => log_message,
      Labkit::Fields::ADDITIONAL_DETAILS => "field_count: #{field_count}, throttled: #{throttled}"
    ).once
  end

  context 'when the request is within the limit' do
    let(:alias_count) { request_limit }

    it 'resolves every field without logging' do
      post_graphql(query, current_user: owner)

      expect(graphql_errors).to be_nil
      expect(a_request(:post, graphql_url)).to have_been_made.times(request_limit)
      expect(Gitlab::AppJsonLogger).not_to have_received(:info)
        .with(hash_including(Labkit::Fields::LOG_MESSAGE => log_message))
    end
  end

  context 'when the request is over the limit' do
    before do
      stub_feature_flags(enforce_subscription_usage_request_limits: root_group)
    end

    it 'resolves the fields within the limit and returns an error for the rest' do
      post_graphql(query, current_user: owner)

      expect(response).to have_gitlab_http_status(:ok)
      expect(a_request(:post, graphql_url)).to have_been_made.times(request_limit)

      request_limit.times do |index|
        expect(graphql_data_at(:"usage#{index}", :lastEventTransactionAt)).to eq('2025-10-01T16:19:59Z')
      end

      expect(graphql_data_at(:"usage#{request_limit}")).to be_nil
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => request_limit_error, 'path' => ["usage#{request_limit}"])
      )
      expect_request_limit_logged('Resolvers::GitlabSubscriptions::SubscriptionUsageResolver',
        field_count: alias_count, throttled: true)
    end

    context 'when the request is more than one field over the limit' do
      let(:alias_count) { request_limit + 2 }

      it 'returns an error and logs once for each field over the limit' do
        post_graphql(query, current_user: owner)

        expect(a_request(:post, graphql_url)).to have_been_made.times(request_limit)
        expect(graphql_errors).to contain_exactly(
          a_hash_including('message' => request_limit_error, 'path' => ["usage#{request_limit}"]),
          a_hash_including('message' => request_limit_error, 'path' => ["usage#{request_limit + 1}"])
        )
        expect_request_limit_logged('Resolvers::GitlabSubscriptions::SubscriptionUsageResolver',
          field_count: request_limit + 1, throttled: true)
        expect_request_limit_logged('Resolvers::GitlabSubscriptions::SubscriptionUsageResolver',
          field_count: request_limit + 2, throttled: true)
      end
    end
  end

  context 'when the request has multiplexed operations' do
    let(:queries) { Array.new(alias_count) { { query: "{ #{usage_field} }" } } }

    it 'counts the fields of every operation against one limit' do
      post_multiplex(queries, current_user: owner)

      expect(a_request(:post, graphql_url)).to have_been_made.times(request_limit)
      expect(json_response.first(request_limit).pluck('errors')).to all(be_nil)
      expect(json_response.last['errors']).to contain_exactly(
        a_hash_including('message' => request_limit_error, 'path' => ['subscriptionUsage'])
      )
      expect_request_limit_logged('Resolvers::GitlabSubscriptions::SubscriptionUsageResolver',
        field_count: alias_count, throttled: true)
    end
  end

  context 'when the request limit rejects a field' do
    let(:aliases) { Array.new(alias_count) { |index| "usage#{index}: #{field}" }.join("\n") }
    let(:query) { "{ #{aliases} }" }

    before do
      stub_licensed_features(group_usage_billing: true)
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
    end

    shared_examples 'a request limit that runs before the rate limit' do
      it 'does not check the rate limit for the rejected field' do
        post_graphql(query, current_user: owner)

        expect(graphql_errors).to contain_exactly(a_hash_including('message' => request_limit_error))
        expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
          .with(rate_limit_key, scope: { user: owner }).exactly(request_limit).times
      end
    end

    context 'with subscriptionUsage' do
      let(:field) { %(subscriptionUsage(namespacePath: "#{root_group.full_path}") { lastEventTransactionAt }) }
      let(:rate_limit_key) { :subscription_usage_per_minute }

      it_behaves_like 'a request limit that runs before the rate limit'
    end

    context 'with trialUsage' do
      let(:field) { %(trialUsage(namespacePath: "#{root_group.full_path}") { activeTrial { startDate } }) }
      let(:rate_limit_key) { :subscription_usage_per_minute }

      it_behaves_like 'a request limit that runs before the rate limit'
    end

    context 'with creditsUsage' do
      let(:field) { %(creditsUsage(namespacePath: "#{root_group.full_path}") { startDate }) }
      let(:query) { "{ currentUser { #{aliases} } }" }
      let(:rate_limit_key) { :credits_usage_per_minute }

      it_behaves_like 'a request limit that runs before the rate limit'
    end
  end

  context 'when the request has fields that the user cannot access' do
    let_it_be(:other_group) { create(:group) }

    let(:selection) do
      denied = Array.new(request_limit + 1) { |index| "denied#{index}: #{field.call(other_group)}" }
      allowed = Array.new(request_limit) { |index| "usage#{index}: #{field.call(root_group)}" }

      (denied + allowed).join("\n")
    end

    let(:query) { "{ #{selection} }" }
    let(:allowed_path) { ->(index) { [:"usage#{index}"] } }

    before do
      stub_licensed_features(group_usage_billing: true)
    end

    shared_examples 'a request limit that does not count the denied fields' do
      it 'resolves the allowed fields without a limit error or a log' do
        post_graphql(query, current_user: owner)

        request_limit.times do |index|
          expect(graphql_data_at(*allowed_path.call(index))).to be_present
        end

        expect(graphql_errors).to be_present
        expect(graphql_errors).not_to include(a_hash_including('message' => request_limit_error))
        expect(Gitlab::AppJsonLogger).not_to have_received(:info)
          .with(hash_including(Labkit::Fields::LOG_MESSAGE => log_message))
      end
    end

    context 'with subscriptionUsage' do
      let(:field) { ->(group) { %(subscriptionUsage(namespacePath: "#{group.full_path}") { lastEventTransactionAt }) } }

      it_behaves_like 'a request limit that does not count the denied fields'
    end

    context 'with trialUsage' do
      let(:field) { ->(group) { %(trialUsage(namespacePath: "#{group.full_path}") { activeTrial { startDate } }) } }

      it_behaves_like 'a request limit that does not count the denied fields'
    end

    context 'with creditsUsage' do
      let(:field) { ->(group) { %(creditsUsage(namespacePath: "#{group.full_path}") { startDate }) } }
      let(:query) { "{ currentUser { #{selection} } }" }
      let(:allowed_path) { ->(index) { [:current_user, :"usage#{index}"] } }

      it_behaves_like 'a request limit that does not count the denied fields'
    end
  end

  context 'when the request is for the instance subscription' do
    let_it_be(:admin) { create(:admin) }

    let(:usage_field) { 'subscriptionUsage { lastEventTransactionAt }' }

    it 'returns an error for the field over the limit and logs it without a root namespace' do
      post_graphql(query, current_user: admin)

      expect(graphql_data_at(:"usage#{request_limit}")).to be_nil
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => request_limit_error, 'path' => ["usage#{request_limit}"])
      )
      expect(Gitlab::AppJsonLogger).to have_received(:info).with(
        Labkit::Fields::CLASS_NAME => 'Resolvers::GitlabSubscriptions::SubscriptionUsageResolver',
        Labkit::Fields::GL_USER_ID => admin.id,
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => nil,
        Labkit::Fields::LOG_MESSAGE => log_message,
        Labkit::Fields::ADDITIONAL_DETAILS => "field_count: #{alias_count}, throttled: true"
      ).once
    end
  end

  context 'when GitLab.com subscriptions are not available' do
    let_it_be(:admin) { create(:admin) }

    let(:usage_field) { 'subscriptionUsage { lastEventTransactionAt }' }

    before do
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    it 'resolves every field without a limit error or a log' do
      post_graphql(query, current_user: admin)

      expect(graphql_errors).to be_nil
      expect(a_request(:post, graphql_url)).to have_been_made.times(alias_count)
      expect(Gitlab::AppJsonLogger).not_to have_received(:info)
        .with(hash_including(Labkit::Fields::LOG_MESSAGE => log_message))
    end
  end

  context 'when the request mixes subscription usage fields' do
    let(:subscription_usage_aliases) do
      Array.new(request_limit - 1) { |index| "usage#{index}: #{usage_field}" }.join("\n")
    end

    let(:query) do
      <<~GQL
        {
          #{subscription_usage_aliases}
          trialUsage(namespacePath: "#{root_group.full_path}") { activeTrial { startDate } }
          currentUser {
            creditsUsage(namespacePath: "#{root_group.full_path}") { startDate }
          }
        }
      GQL
    end

    before do
      stub_licensed_features(group_usage_billing: true)
    end

    it 'counts every field against one limit' do
      post_graphql(query, current_user: owner)

      expect(graphql_data_at(:current_user, :credits_usage)).to be_nil
      expect(graphql_errors).to contain_exactly(
        a_hash_including('message' => request_limit_error, 'path' => %w[currentUser creditsUsage])
      )
      expect_request_limit_logged('Resolvers::GitlabSubscriptions::User::CreditsUsageResolver',
        field_count: request_limit + 1, throttled: true)
    end
  end

  context 'when the enforce_subscription_usage_request_limits feature flag is disabled' do
    before do
      stub_feature_flags(enforce_subscription_usage_request_limits: false)
    end

    it 'resolves every field and logs the field over the limit' do
      post_graphql(query, current_user: owner)

      expect(graphql_errors).to be_nil
      expect(a_request(:post, graphql_url)).to have_been_made.times(alias_count)
      expect_request_limit_logged('Resolvers::GitlabSubscriptions::SubscriptionUsageResolver',
        field_count: alias_count, throttled: false)
    end
  end
end
