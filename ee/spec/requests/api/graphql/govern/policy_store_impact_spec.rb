# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Policy store impact', feature_category: :security_policy_management do
  include GraphqlHelpers
  include_context 'with policy store service authorization'
  include_context 'with policy store group containers'

  let_it_be(:compliant_project) { create(:project, group: group, only_allow_merge_if_pipeline_succeeds: true) }
  let_it_be(:violating_project) { create(:project, group: group, only_allow_merge_if_pipeline_succeeds: false) }
  let_it_be(:other_group_violating_project) do
    create(:project, group: other_group, only_allow_merge_if_pipeline_succeeds: false)
  end

  let(:setting_rule) do
    { type: 'setting_validation', value: { setting: 'only_allow_merge_if_pipeline_succeeds', value: true } }
  end

  let(:arguments) { { rules: [setting_rule] } }

  let(:impact_fields) do
    <<~FIELDS
      impact(rules: $rules, policyScope: $policyScope, scopeRego: $scopeRego) {
        projectsInScopeCount
        violatingCount
        compliantCount
        complete
        unavailableReason
        violatingProjects { id name fullPath webUrl webPath }
      }
    FIELDS
  end

  def project_entry(project)
    {
      'id' => project.to_global_id.to_s, 'name' => project.name, 'fullPath' => project.full_path,
      'webUrl' => project.web_url, 'webPath' => "/#{project.full_path}"
    }
  end

  describe 'Organization.policyStore.impact' do
    let(:current_user) { owner }

    let(:query) do
      <<~QUERY
        query organizationImpact(
          $id: OrganizationsOrganizationID!, $rules: [JSON!]!, $policyScope: JSON, $scopeRego: String
        ) {
          organization(id: $id) { policyStore { #{impact_fields} } }
        }
      QUERY
    end

    subject(:request) do
      post_graphql(query, current_user: current_user,
        variables: { id: organization.to_global_id.to_s }.merge(arguments))
    end

    def impact
      graphql_data_at(:organization, :policy_store, :impact)
    end

    it 'returns the counts and the violating projects of the whole organization' do
      request

      expect(impact).to eq(
        'projectsInScopeCount' => 3, 'violatingCount' => 2, 'compliantCount' => 1, 'complete' => true,
        'unavailableReason' => nil,
        'violatingProjects' => [project_entry(violating_project), project_entry(other_group_violating_project)]
      )
    end

    context 'with an authored scope' do
      let(:arguments) do
        { rules: [setting_rule], policyScope: { projects: { including: [{ id: violating_project.id }] } } }
      end

      it 'checks the scoped projects only' do
        request

        expect(impact).to include('projectsInScopeCount' => 1, 'violatingCount' => 1)
      end
    end

    context 'with a custom rule' do
      let(:arguments) { { rules: [{ type: 'custom', value: 'package governance' }] } }

      it 'reports the analysis as unavailable instead of failing' do
        request

        expect(impact).to include(
          'complete' => false, 'projectsInScopeCount' => 0, 'unavailableReason' => 'UNSUPPORTED_RULE_TYPE'
        )
      end
    end

    context 'with a scope written in Rego' do
      let(:arguments) { { rules: [setting_rule], scopeRego: 'package gitlab.scope' } }

      it 'reports the reason as a code' do
        request

        expect(impact).to include('complete' => false, 'unavailableReason' => 'REGO_SCOPE')
      end
    end

    context 'when the policy engine cannot derive violation details' do
      before do
        allow(Gitlab::PolicyStore).to receive(:violation_details_for).and_raise(Gitlab::PolicyStore::EngineError)
      end

      it 'reports the reason as a code' do
        request

        expect(impact).to include('complete' => false, 'unavailableReason' => 'VIOLATION_DETAILS_UNAVAILABLE')
      end
    end

    context 'when the user has run too many analyses' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:govern_policy_impact, scope: { user: current_user }).and_return(true)
      end

      it 'returns the limit as a rate-limited error with the retry delay', :aggregate_failures do
        request

        expect(graphql_errors).to contain_exactly(
          a_hash_including(
            'message' => 'Too many impact analyses were requested. Try again later.',
            'extensions' => { 'error_type' => 'rate_limited', 'limit' => 'govern_policy_impact',
                              'retry_after_seconds' => 60 }
          )
        )
      end
    end

    context 'when the user runs one analysis more than the limit allows', :clean_gitlab_redis_rate_limiting do
      let(:limit) do
        Gitlab::ApplicationRateLimiter.enforced_limit_for(:govern_policy_impact, scope: { user: current_user })
      end

      # @note The memoized request runs once per example, so each call posts anew.
      def post_impact
        post_graphql(query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s }.merge(arguments))
      end

      it 'answers every call up to the limit and refuses the next one', :aggregate_failures do
        expect(limit).to eq(30)

        limit.times do
          post_impact

          expect_graphql_errors_to_be_empty
          expect(impact).to include('violatingCount' => 2)
        end

        post_impact

        expect_graphql_errors_to_include('Too many impact analyses were requested. Try again later.')
        expect(impact).to be_nil
      end
    end

    context 'with an invalid rule' do
      let(:arguments) { { rules: [{ type: 'setting_validation', value: { value: true } }] } }

      it 'returns the validation error' do
        request

        expect_graphql_errors_to_include('rule 0: setting_validation rule requires a setting name')
      end
    end

    context 'when the policy engine faults while checking a rule' do
      let(:rule) do
        { type: 'ai_tool_call_control', value: { target: 'command', blocked_patterns: ['npm publish'] } }
      end

      # A JSON string keeps the helper from camelizing the rule's snake_case keys.
      subject(:request) do
        post_graphql(query, current_user: current_user,
          variables: { id: organization.to_global_id.to_s, rules: [rule] }.to_json)
      end

      before do
        allow(Gitlab::PolicyStore::RegoValidator).to receive(:unsupported_regexes)
          .and_raise(Gitlab::PolicyStore::EngineError, 'engine unavailable')
      end

      it 'tracks the fault once and returns its message', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Gitlab::PolicyStore::EngineError), organization_id: organization.id).once

        request

        expect(graphql_errors).to contain_exactly(a_hash_including('message' => 'engine unavailable'))
      end
    end

    # The field's authorization and the parent gate return null before the resolver
    # runs, so the resolver's own null path is only reachable with a stubbed service.
    context 'when the service reports a gate the field already enforces' do
      before do
        allow_next_instance_of(::Security::SecurityOrchestrationPolicies::PolicyStore::ImpactService) do |service|
          allow(service).to receive(:execute).and_return(
            ServiceResponse.error(message: 'not authorized', reason: :forbidden)
          )
        end
      end

      it 'returns null without an error or a tracked exception', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).not_to receive(:track_exception)

        request

        expect_graphql_errors_to_be_empty
        expect(impact).to be_nil
      end
    end

    context 'when the service fails for an unmapped reason' do
      before do
        allow_next_instance_of(::Security::SecurityOrchestrationPolicies::PolicyStore::ImpactService) do |service|
          allow(service).to receive(:execute).and_return(
            ServiceResponse.error(message: 'store internals', reason: :unavailable)
          )
        end
      end

      it 'tracks the reason and surfaces a generic error', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(Resolvers::Govern::ImpactResolver::UnmappedReasonError),
          service_message: 'store internals'
        )

        request

        expect(graphql_errors).to contain_exactly(
          a_hash_including('message' => Resolvers::Govern::ImpactResolver::UNMAPPED_REASON_MESSAGE)
        )
      end
    end

    context 'with both scope arguments' do
      let(:arguments) do
        { rules: [setting_rule], policyScope: { projects: {} }, scopeRego: 'package gitlab.scope' }
      end

      it 'returns the conflict as an error' do
        request

        expect_graphql_errors_to_include('Only one of policy_scope or scope_rego can be provided')
      end
    end

    context 'without rules' do
      let(:arguments) { { rules: [] } }

      it 'is refused by the argument validation' do
        request

        expect_graphql_errors_to_include(/rules/)
      end
    end

    context 'when the field is requested twice in one query' do
      let(:query) do
        <<~QUERY
          query organizationImpact($id: OrganizationsOrganizationID!, $rules: [JSON!]!) {
            organization(id: $id) {
              policyStore {
                first: impact(rules: $rules) { violatingCount }
                second: impact(rules: $rules) { violatingCount }
              }
            }
          }
        QUERY
      end

      it 'refuses the second check' do
        request

        expect_graphql_errors_to_include('"impact" field can be requested only for 1 PolicyStore(s) at a time.')
      end
    end

    context 'when the user is not an owner of the organization' do
      let(:current_user) { non_owner }

      it 'returns null for the field' do
        request

        expect(graphql_data_at(:organization, :policy_store)).to be_present
        expect(impact).to be_nil
      end
    end

    context 'when the experiment is not active for the organization' do
      before do
        ::Organizations::OrganizationSetting.for(organization.id).update!(policy_store_experiment_enabled: false)
      end

      it 'returns null for the policy store' do
        request

        expect(graphql_data_at(:organization, :policy_store)).to be_nil
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_govern_policy, :read_organization] do
      let_it_be(:granular_organization) { create(:organization) }

      let(:user) { create(:organization_user, :owner, organization: granular_organization).user }
      let(:boundary_object) { :instance }
      let(:query) do
        <<~QUERY
          query organizationImpact($id: OrganizationsOrganizationID!, $rules: [JSON!]!) {
            organization(id: $id) { policyStore { impact(rules: $rules) { complete } } }
          }
        QUERY
      end

      let(:request) do
        post_graphql(query, variables: { id: granular_organization.to_global_id.to_s, rules: [setting_rule] },
          token: { personal_access_token: pat })
      end

      before do
        opt_organization_into_policy_store!(granular_organization)
      end
    end
  end

  describe 'Project.policyStore.impact' do
    let(:current_user) { group_owner }

    let(:query) do
      <<~QUERY
        query projectImpact($fullPath: ID!, $rules: [JSON!]!) {
          project(fullPath: $fullPath) { policyStore { impact(rules: $rules) { complete } } }
        }
      QUERY
    end

    it 'returns an error naming the unsupported container, not an authorization failure' do
      post_graphql(query, current_user: current_user,
        variables: { fullPath: violating_project.full_path, rules: [setting_rule] })

      expect_graphql_errors_to_include(
        'Impact analysis is not available for a project. Preview the policy from its group or organization.'
      )
    end
  end

  describe 'Group.policyStore.impact' do
    let(:current_user) { group_owner }

    let(:query) do
      <<~QUERY
        query groupImpact($fullPath: ID!, $rules: [JSON!]!, $policyScope: JSON, $scopeRego: String) {
          group(fullPath: $fullPath) { policyStore { #{impact_fields} } }
        }
      QUERY
    end

    subject(:request) do
      post_graphql(query, current_user: current_user, variables: { fullPath: group.full_path }.merge(arguments))
    end

    def impact
      graphql_data_at(:group, :policy_store, :impact)
    end

    it "returns the counts of the group's own subtree only" do
      request

      expect(impact).to include(
        'projectsInScopeCount' => 2, 'violatingCount' => 1, 'compliantCount' => 1, 'complete' => true,
        'violatingProjects' => [project_entry(violating_project)]
      )
    end

    context 'when the user is a developer of the group' do
      let_it_be(:group_developer) { create(:user, developer_of: group) }

      let(:current_user) { group_developer }

      it 'returns null for the field' do
        request

        expect(graphql_data_at(:group, :policy_store)).to be_present
        expect(impact).to be_nil
      end
    end
  end
end
