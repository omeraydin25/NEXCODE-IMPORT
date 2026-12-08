# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization policyStore policyEvaluations', feature_category: :security_policy_management do
  include GraphqlHelpers
  include_context 'with the policy store experiment active'

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_owner) { create(:organization_user, :owner, organization: organization).user }
  let_it_be(:organization_member) { create(:organization_user, organization: organization).user }

  let_it_be(:evaluation) do
    create(:govern_policy_evaluation, policy: create(:govern_policy, :without_namespace, organization: organization))
  end

  let(:current_user) { organization_owner }
  let(:filters) { {} }

  let(:query) do
    <<~QUERY
      query organizationPolicyStorePolicyEvaluations(
        $id: OrganizationsOrganizationID!, $policyId: Int, $mode: GovernPolicyEvaluationMode,
        $verdict: GovernPolicyEvaluationVerdict, $evaluatedAfter: Time, $evaluatedBefore: Time,
        $first: Int, $after: String
      ) {
        organization(id: $id) {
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

  before do
    opt_organization_into_policy_store!(organization)
  end

  subject(:request) do
    post_graphql(query, current_user: current_user, variables: { id: organization.to_global_id.to_s }.merge(filters))
  end

  def policy_store
    graphql_data.dig('organization', 'policyStore')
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

  context 'with filters and pagination arguments' do
    let(:filters) { { policyId: non_existing_record_id, mode: 'ENFORCE', verdict: 'DENY', first: 5, after: 'token' } }

    it 'accepts them and returns null evaluations' do
      expect_evaluations_resolved

      request

      expect_graphql_errors_to_be_empty
      expect(policy_store['policyEvaluations']).to be_nil
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_govern_policy, :read_organization] do
    let_it_be(:granular_organization) { create(:organization) }

    let(:user) { create(:organization_user, :owner, organization: granular_organization).user }
    let(:boundary_object) { :instance }
    let(:query) do
      <<~QUERY
        query organizationPolicyStorePolicyEvaluations($id: OrganizationsOrganizationID!) {
          organization(id: $id) {
            policyStore {
              policyEvaluations { nodes { verdict } }
            }
          }
        }
      QUERY
    end

    let(:request) do
      post_graphql(query, variables: { id: granular_organization.to_global_id.to_s },
        token: { personal_access_token: pat })
    end

    before do
      opt_organization_into_policy_store!(granular_organization)
    end
  end

  describe 'granular token scope' do
    let(:user) { organization_owner }

    def granular_token(boundary_object, permissions)
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.for_permission(permission).min_by(&:name).name
        end.uniq)
    end

    def request_with(token)
      post_graphql(query, variables: { id: organization.to_global_id.to_s }, token: { personal_access_token: token })
    end

    # The shared examples pass on a null field whether or not the token is allowed.
    it 'resolves evaluations for a token scoped to the instance' do
      token = granular_token(:instance, [:read_govern_policy, :read_organization])
      expect_evaluations_resolved

      request_with(token)

      expect(policy_store['policyEvaluations']).to be_nil
    end

    it 'does not resolve evaluations for a token without read_govern_policy' do
      token = granular_token(:instance, [:read_organization])
      expect_evaluations_denied

      request_with(token)

      expect(policy_store).to be_present
    end
  end

  context 'when the user is an organization member without the owner role' do
    let(:current_user) { organization_member }

    it 'returns null evaluations while the catalogs stay reachable' do
      expect_evaluations_denied

      request

      expect(policy_store).to be_present
      expect(policy_store['policyEvaluations']).to be_nil
      expect_graphql_errors_to_be_empty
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
