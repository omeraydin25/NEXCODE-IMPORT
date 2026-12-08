# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Group policyStore policyEvaluations', feature_category: :security_policy_management do
  include GraphqlHelpers
  include_context 'with policy store service authorization'
  include_context 'with policy store group containers'

  let_it_be(:group_developer) { create(:user, developer_of: group) }
  let_it_be(:evaluation) { create(:govern_policy_evaluation, policy: create(:govern_policy, namespace: group)) }

  let(:current_user) { group_owner }
  let(:filters) { {} }

  let(:query) do
    <<~QUERY
      query groupPolicyStorePolicyEvaluations(
        $fullPath: ID!, $policyId: Int, $mode: GovernPolicyEvaluationMode,
        $verdict: GovernPolicyEvaluationVerdict, $evaluatedAfter: Time, $evaluatedBefore: Time,
        $first: Int, $after: String
      ) {
        group(fullPath: $fullPath) {
          policyStore {
            policyEvaluations(
              policyId: $policyId, mode: $mode, verdict: $verdict,
              evaluatedAfter: $evaluatedAfter, evaluatedBefore: $evaluatedBefore,
              first: $first, after: $after
            ) {
              count
              pageInfo { hasNextPage endCursor }
              nodes { id policyId verdict project { id } violations { id details } }
            }
          }
        }
      }
    QUERY
  end

  subject(:request) do
    post_graphql(query, current_user: current_user, variables: { fullPath: group.full_path }.merge(filters))
  end

  def policy_store
    graphql_data.dig('group', 'policyStore')
  end

  def evaluations
    policy_store&.dig('policyEvaluations', 'nodes')
  end

  # @note Authorized and denied reads both return null, so authorization shows in whether the resolver runs.
  def expect_evaluations_resolved
    expect_next_instance_of(Resolvers::Govern::PolicyEvaluationsResolver) do |resolver|
      expect(resolver).to receive(:resolve).and_call_original
    end
  end

  def expect_evaluations_denied
    expect(Resolvers::Govern::PolicyEvaluationsResolver).not_to receive(:new)
  end

  it 'returns null evaluations, so clients show them as unknown rather than as none' do
    expect_evaluations_resolved

    request

    expect_graphql_errors_to_be_empty
    expect(policy_store).to be_present
    expect(policy_store['policyEvaluations']).to be_nil
  end

  it 'serves a group Owner who cannot read the policies of the organization' do
    expect(Ability.allowed?(group_owner, :read_govern_policy, organization)).to be(false)
    expect_evaluations_resolved

    request

    expect(evaluations).to be_nil
  end

  context 'with filters and pagination arguments' do
    let(:filters) { { policyId: non_existing_record_id, verdict: 'ALLOW', first: 5, after: 'token' } }

    it 'accepts them and returns null evaluations' do
      expect_evaluations_resolved

      request

      expect_graphql_errors_to_be_empty
      expect(evaluations).to be_nil
    end
  end

  describe 'granular token permissions' do
    # The token owner has to live in the group's organization: the granular token
    # factory takes its organization from the user and rejects a mismatch.
    let(:user) { create(:user, organization: organization, owner_of: group) }
    let(:query) do
      <<~QUERY
        query groupPolicyStorePolicyEvaluations($fullPath: ID!) {
          group(fullPath: $fullPath) {
            policyStore {
              policyEvaluations { nodes { verdict } }
            }
          }
        }
      QUERY
    end

    let(:request) do
      post_graphql(query, variables: { fullPath: group.full_path }, token: { personal_access_token: pat })
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_group, :read_govern_policy] do
      let(:boundary_object) { group }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_group, :read_govern_policy] do
      let(:boundary_object) { :instance }
    end

    def granular_token(boundary_object, permissions)
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.for_permission(permission).min_by(&:name).name
        end.uniq)
    end

    # The shared examples pass on a null field whether or not the token is allowed.
    it 'resolves evaluations for a token scoped to the group' do
      pat = granular_token(group, [:read_group, :read_govern_policy])
      expect_evaluations_resolved

      post_graphql(query, variables: { fullPath: group.full_path }, token: { personal_access_token: pat })

      expect(evaluations).to be_nil
    end

    it 'does not resolve evaluations for a token without read_govern_policy' do
      pat = granular_token(group, [:read_group])
      expect_evaluations_denied

      post_graphql(query, variables: { fullPath: group.full_path }, token: { personal_access_token: pat })

      expect(policy_store).to be_present
    end
  end

  context 'when the user is a group member without the owner role' do
    let(:current_user) { group_developer }

    it 'returns null evaluations while the catalogs stay reachable' do
      expect_evaluations_denied

      request

      expect(policy_store).to be_present
      expect(policy_store['policyEvaluations']).to be_nil
      expect_graphql_errors_to_be_empty
    end
  end

  context 'when the user owns a sibling group in the same organization' do
    let(:current_user) { create(:user, owner_of: other_group) }

    it 'returns null evaluations' do
      expect_evaluations_denied

      request

      expect(evaluations).to be_nil
      expect_graphql_errors_to_be_empty
    end
  end

  context 'when the group has not opted into the experiment' do
    let_it_be(:opted_out_group) do
      create(:group, organization: organization).tap do |g|
        g.namespace_settings.update!(policy_store_experiment_enabled: false)
        g.add_owner(group_owner)
      end
    end

    it 'returns a null policyStore' do
      post_graphql(query, current_user: current_user, variables: { fullPath: opted_out_group.full_path })

      expect(policy_store).to be_nil
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(security_policies_v2: false)
    end

    it 'returns a null policyStore, so the flag works as a kill switch on its own' do
      request

      expect(policy_store).to be_nil
    end
  end
end
