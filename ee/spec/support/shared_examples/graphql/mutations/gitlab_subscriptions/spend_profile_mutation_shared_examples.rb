# frozen_string_literal: true

# Use with the 'with a spend profile mutation' shared context.
RSpec.shared_examples 'a spend profile mutation' do
  shared_examples 'returns the spend profile' do
    it 'calls CustomersDot and returns the spend profile', :aggregate_failures do
      client = stub_client(**client_options)

      post_graphql_mutation(mutation, current_user: current_user)

      expect(client).to have_received(client_method).with(**client_args)
      expect(mutation_response['errors']).to eq([])
      expect(mutation_response['spendProfile']).to eq(spend_profile.deep_stringify_keys)
    end
  end

  shared_examples 'denies access without calling CustomersDot' do
    it 'returns a resource not available error' do
      expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_include(/does not exist or you don't have permission/)
    end
  end

  shared_examples 'reports the disabled feature flag without calling CustomersDot' do
    it 'returns a resource not available error naming the flag' do
      expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_include(/spend_profiles_graphql_api feature flag is disabled/)
    end
  end

  context 'on GitLab.com (namespace scope)', :saas_gitlab_com_subscriptions do
    let(:client_options) { {} }

    context 'when the user is a top-level group Owner' do
      let(:current_user) { owner }

      it_behaves_like 'returns the spend profile'

      it_behaves_like 'authorizing granular token permissions for GraphQL', :update_subscription_usage_cap do
        before do
          stub_client
        end

        let(:user) { owner }
        let(:boundary_object) { root_group }
        let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
      end

      context 'with organizationId given as null' do
        let(:scope_args) { { namespace_path: root_group.full_path, organization_id: nil } }

        it_behaves_like 'returns the spend profile'
      end

      context 'when CustomersDot returns payload errors' do
        it 'returns them as errors', :aggregate_failures do
          stub_client(response: { success: false, errors: ['Something went wrong'] })

          post_graphql_mutation(mutation, current_user: current_user)

          expect(mutation_response['spendProfile']).to be_nil
          expect(mutation_response['errors']).to eq(['Something went wrong'])
        end
      end

      context 'when CustomersDot returns success without a spend profile' do
        it 'returns no spend profile and no errors', :aggregate_failures do
          stub_client(response: { success: true, spendProfile: nil })

          post_graphql_mutation(mutation, current_user: current_user)

          expect(mutation_response['errors']).to eq([])
          expect(mutation_response['spendProfile']).to be_nil
        end
      end

      context 'when CustomersDot returns a top-level error' do
        it 'tracks it and returns an internal server error', :aggregate_failures do
          stub_cdot_http_response(top_level_error_response('Spend profiles API is not enabled'))
          expect(Gitlab::ErrorTracking).to receive(:track_and_raise_exception)
            .with(an_instance_of(Gitlab::SubscriptionPortal::SubscriptionUsageClient::ResponseError), anything)
            .and_call_original

          post_graphql_mutation(mutation, current_user: current_user)

          expect(graphql_errors.first['message']).to start_with('Internal server error')
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'reports the disabled feature flag without calling CustomersDot'

        it 'does not count the call toward the rate limit' do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          expect(Gitlab::ApplicationRateLimiter)
            .not_to receive(:throttled?).with(:budget_cap_update_per_minute, anything)

          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(/spend_profiles_graphql_api feature flag is disabled/)
        end
      end

      context 'when the feature flag is enabled for this group only' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: root_group)
        end

        it_behaves_like 'returns the spend profile'
      end

      context 'when the feature flag is enabled for another group only' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: create(:group))
        end

        it_behaves_like 'reports the disabled feature flag without calling CustomersDot'
      end

      context 'when the user is rate limited' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(:budget_cap_update_per_minute, scope: { user: owner }).and_return(true)
        end

        it 'returns the throttled error without calling CustomersDot' do
          expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(Gitlab::ApplicationRateLimiter.throttled_error_message)
        end
      end

      context 'when the namespace is a subgroup' do
        let(:scope_args) { { namespace_path: create(:group, parent: root_group).full_path } }

        it_behaves_like 'denies access without calling CustomersDot'
      end

      context 'when the namespace does not exist' do
        let(:scope_args) { { namespace_path: 'non-existent-group' } }

        it_behaves_like 'denies access without calling CustomersDot'
      end

      context "when the namespace is the user's personal namespace" do
        let(:scope_args) { { namespace_path: create(:user_namespace, owner: owner).full_path } }

        it_behaves_like 'denies access without calling CustomersDot'
      end
    end

    where(:role) { %i[maintainer developer guest non_member] }

    with_them do
      let(:current_user) { public_send(role) }

      it_behaves_like 'denies access without calling CustomersDot'

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'denies access without calling CustomersDot'
      end
    end

    context 'when the user is an admin', :enable_admin_mode do
      let(:current_user) { admin }

      it_behaves_like 'returns the spend profile'

      context 'without a group or organization while the flag is enabled per group' do
        let(:scope_args) { {} }

        before do
          stub_feature_flags(spend_profiles_graphql_api: root_group)
        end

        it_behaves_like 'reports the disabled feature flag without calling CustomersDot'
      end
    end

    context 'when no user is signed in' do
      let(:current_user) { nil }

      it_behaves_like 'denies access without calling CustomersDot'
    end
  end

  context 'with an organization', :saas_gitlab_com_subscriptions do
    let_it_be(:org_subscription) { create(:organization_gitlab_subscription) }
    let_it_be(:organization) { org_subscription.organization }
    let_it_be(:billed_group) { org_subscription.gitlab_subscription.namespace }
    let_it_be(:organization_owner) { create(:user, owner_of: organization) }
    let_it_be(:billed_group_owner) { create(:user) }

    let(:scope_args) { { organization_id: organization.to_global_id.to_s } }

    before_all do
      billed_group.add_owner(billed_group_owner)
    end

    context 'when the user is an organization owner' do
      let(:current_user) { organization_owner }
      let(:client_options) { { namespace_id: billed_group.id } }

      it_behaves_like 'returns the spend profile'

      context 'when the feature flag is enabled for the billing group' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: billed_group)
        end

        it_behaves_like 'returns the spend profile'
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'reports the disabled feature flag without calling CustomersDot'
      end

      context 'when namespace_path is also given' do
        let(:scope_args) { super().merge(namespace_path: billed_group.full_path) }

        it 'returns a mutually exclusive argument error' do
          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(/Only one of \[namespacePath, organizationId\] arguments is allowed/)
        end
      end
    end

    context 'when the user owns the billing group but not the organization' do
      let(:current_user) { billed_group_owner }

      it_behaves_like 'denies access without calling CustomersDot'

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'denies access without calling CustomersDot'
      end

      context 'with the billing group path' do
        let(:scope_args) { { namespace_path: billed_group.full_path } }

        it_behaves_like 'denies access without calling CustomersDot'
      end
    end
  end

  context 'on self-managed (instance scope)' do
    let(:license) { build(:license) }

    let(:scope_args) { {} }
    let(:client_options) { { license_key: license.data, namespace_id: nil } }

    before do
      allow(License).to receive_messages(billable_license: license, current: license)
    end

    context 'when the user is an instance admin', :enable_admin_mode do
      let(:current_user) { admin }

      it_behaves_like 'returns the spend profile'

      it_behaves_like 'authorizing granular token permissions for GraphQL', :update_subscription_usage_cap do
        before do
          stub_client(**client_options)
        end

        let(:user) { admin }
        let(:boundary_object) { :instance }
        let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(spend_profiles_graphql_api: false)
        end

        it_behaves_like 'reports the disabled feature flag without calling CustomersDot'
      end

      context 'when no license is present' do
        before do
          allow(License).to receive_messages(billable_license: nil, current: nil)
        end

        it_behaves_like 'denies access without calling CustomersDot'
      end
    end

    context 'when the user is not an admin' do
      let(:current_user) { owner }

      it_behaves_like 'denies access without calling CustomersDot'
    end
  end
end

RSpec.shared_examples 'a rate limited spend profile mutation' do
  include GraphqlHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:admin) { create(:admin) }
  let_it_be(:group) { create(:group, owners: owner) }

  let(:client) { instance_double(Gitlab::SubscriptionPortal::SubscriptionUsageClient) }

  before do
    allow(Gitlab::SubscriptionPortal::SubscriptionUsageClient).to receive(:new).and_return(client)
    allow(client).to receive(client_method).and_return(
      { success: true, spendProfile: { id: '7', name: 'Team A', sharedCapEnabled: false, isDefault: false } }
    )
  end

  def resolve_or_error(user, **args)
    described_class.new(object: nil, context: query_context(user: user), field: nil).resolve(**resolve_args, **args)
  rescue Gitlab::Graphql::Errors::ResourceNotAvailable => e
    e
  end

  context 'with a namespace' do
    it_behaves_like 'subscription usage rate limited resolver' do
      let(:rate_limit_keys) { %i[budget_cap_update_per_minute budget_cap_update_per_hour budget_cap_update_per_day] }
      let(:enforce_flag) { :enforce_budget_cap_rate_limits }
      let(:rate_limit_log_message) { 'Budget cap rate limit exceeded' }
      let(:expected_result_class) { Hash }
      let(:rate_limit_user) { owner }
      let(:rate_limit_namespace) { group }

      def resolve_rate_limited
        resolve_or_error(owner, namespace_path: group.full_path)
      end

      def resolve_unauthorized
        resolve_or_error(create(:user), namespace_path: group.full_path)
      end
    end
  end

  context 'with the instance subscription', :enable_admin_mode do
    let(:license) { build(:license) }

    before do
      allow(License).to receive_messages(billable_license: license, current: license)
    end

    it_behaves_like 'subscription usage rate limited resolver', namespace_actor: false do
      let(:rate_limit_keys) { %i[budget_cap_update_per_minute budget_cap_update_per_hour budget_cap_update_per_day] }
      let(:enforce_flag) { :enforce_budget_cap_rate_limits }
      let(:rate_limit_log_message) { 'Budget cap rate limit exceeded' }
      let(:expected_result_class) { Hash }
      let(:rate_limit_user) { admin }
      let(:rate_limit_namespace) { nil }

      def resolve_rate_limited
        resolve_or_error(admin)
      end

      def resolve_unauthorized
        resolve_or_error(create(:user))
      end
    end
  end
end
