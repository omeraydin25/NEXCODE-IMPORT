# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecurityOrchestrationPolicies::PolicyStore::ImpactService, :policy_store,
  feature_category: :security_policy_management do
  include_context 'with policy store service authorization'
  include_context 'with policy store group containers'

  let_it_be(:compliant_project) { create(:project, group: group, only_allow_merge_if_pipeline_succeeds: true) }
  let_it_be(:violating_project) { create(:project, group: group, only_allow_merge_if_pipeline_succeeds: false) }
  let_it_be(:other_group_violating_project) do
    create(:project, group: other_group, only_allow_merge_if_pipeline_succeeds: false)
  end

  let(:setting_rule) do
    { 'type' => 'setting_validation', 'value' => { 'setting' => 'only_allow_merge_if_pipeline_succeeds',
                                                   'value' => true } }
  end

  let(:params) { { rules: [setting_rule] } }

  subject(:service) { described_class.new(container: container, current_user: current_user, params: params) }

  describe '#execute' do
    it_behaves_like 'a service that requires policy authorization', :read_govern_policy
    it_behaves_like 'a service gated by the policy store experiment', :list

    def impact
      service.execute.payload[:impact]
    end

    it 'checks every project of the organization', :aggregate_failures do
      result = service.execute

      expect(result).to be_success
      expect(result.payload[:impact]).to have_attributes(
        projects_in_scope_count: 3, violating_count: 2, compliant_count: 1, complete: true, unavailable_reason: nil,
        violating_projects: [violating_project, other_group_violating_project]
      )
    end

    context 'with a group container' do
      let(:container) { group }
      let(:current_user) { group_owner }

      it 'checks the subtree of the group only', :aggregate_failures do
        expect(impact).to have_attributes(projects_in_scope_count: 2, violating_count: 1)
        expect(impact.violating_projects).to eq([violating_project])
      end
    end

    context 'with an authored scope' do
      let(:params) do
        { rules: [setting_rule], policy_scope: { 'projects' => { 'including' => [{ 'id' => violating_project.id }] } } }
      end

      it 'passes it to the dry run' do
        expect(impact).to have_attributes(projects_in_scope_count: 1, violating_count: 1)
      end
    end

    shared_examples 'an unavailable analysis' do |reason|
      it 'succeeds with zero counts and the reason, without checking any project', :aggregate_failures do
        expect(Govern::PolicyEngine::Impact::Analysis).not_to receive(:new)

        result = service.execute

        expect(result).to be_success
        expect(result.payload[:impact]).to have_attributes(
          projects_in_scope_count: 0, violating_count: 0, compliant_count: 0, complete: false,
          violating_projects: [], unavailable_reason: reason
        )
      end
    end

    context 'with a custom rule alongside the setting rule' do
      let(:params) { { rules: [setting_rule, { 'type' => 'custom', 'value' => 'package governance' }] } }

      it_behaves_like 'an unavailable analysis', :mixed_rule_types
    end

    context 'with a rule kind the host cannot evaluate' do
      let(:params) { { rules: [{ 'type' => 'custom', 'value' => 'package governance' }] } }

      it_behaves_like 'an unavailable analysis', :unsupported_rule_type
    end

    context 'when the store cannot derive violation details for the rules' do
      before do
        allow(Gitlab::PolicyStore).to receive(:violation_details_for).and_raise(Gitlab::PolicyStore::EngineError)
      end

      it_behaves_like 'an unavailable analysis', :violation_details_unavailable
    end

    context 'with a scope written in Rego' do
      let(:params) { { rules: [setting_rule], scope_rego: 'package gitlab.scope' } }

      it_behaves_like 'an unavailable analysis', :scope_rego
    end

    # The editor words one reason, so the rules are reported before the scope.
    context 'with a rule kind the host cannot evaluate and a scope written in Rego' do
      let(:params) do
        { rules: [{ 'type' => 'custom', 'value' => 'package governance' }], scope_rego: 'package gitlab.scope' }
      end

      it_behaves_like 'an unavailable analysis', :unsupported_rule_type
    end

    context 'with a scope on a security attribute' do
      let(:params) { { rules: [setting_rule], policy_scope: { 'business_impact' => { 'including' => [1] } } } }

      it_behaves_like 'an unavailable analysis', :security_attributes
    end

    context 'with a scope that combines projects and groups' do
      let(:combined_scope) do
        { 'projects' => { 'including' => [{ 'id' => violating_project.id }] },
          'groups' => { 'including' => [{ 'id' => other_group.id }] } }
      end

      let(:params) { { rules: [setting_rule], policy_scope: combined_scope } }

      it_behaves_like 'an unavailable analysis', :combined_inclusions

      context 'when the scope matches any of them, which the resolver unions exactly' do
        let(:params) { { rules: [setting_rule], policy_scope: combined_scope.merge('match_mode' => 'any') } }

        it 'checks the union', :aggregate_failures do
          expect(impact).to have_attributes(projects_in_scope_count: 2, violating_count: 2, complete: true)
          expect(impact.violating_projects).to match_array([violating_project, other_group_violating_project])
        end
      end
    end

    context 'with an inclusion that names nothing' do
      let(:params) { { rules: [setting_rule], policy_scope: { 'projects' => { 'including' => [{}] } } } }

      it_behaves_like 'an unavailable analysis', :empty_inclusion
    end

    context 'with a project container, which the read services accept' do
      let(:container) { violating_project }
      let(:current_user) { group_owner }

      it 'is refused as unsupported rather than widened to the organization', :aggregate_failures do
        expect(Govern::PolicyEngine::Impact::Analysis).not_to receive(:new)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:unsupported_container)
        expect(result.message).to eq(
          'Impact analysis is not available for a project. Preview the policy from its group or organization.'
        )
      end

      context 'when the user cannot read the policies of the project' do
        let(:current_user) { non_owner }

        it 'is forbidden before it is unsupported' do
          expect(service.execute.reason).to eq(:forbidden)
        end
      end
    end

    context 'on GitLab.com, for an organization that is not the default one',
      :saas_policy_store_default_organization_isolation do
      it 'checks every project of the organization' do
        expect(impact).to have_attributes(projects_in_scope_count: 3, violating_count: 2, complete: true)
      end
    end

    context 'when the organization is the default one' do
      include_context 'with the default organization as the policy store container'

      let_it_be(:default_organization_project) do
        create(:project, group: default_organization_group, only_allow_merge_if_pipeline_succeeds: false)
      end

      context 'on GitLab.com, where the default organization holds every tenant',
        :saas_policy_store_default_organization_isolation do
        it 'is refused as unsupported without checking any project', :aggregate_failures do
          expect(Govern::PolicyEngine::Impact::Analysis).not_to receive(:new)

          result = service.execute

          expect(result).to be_error
          expect(result.reason).to eq(:unsupported_container)
          expect(result.message).to eq(
            'Impact analysis is not available for the default organization. Preview the policy from a group.'
          )
        end

        context 'with a group container' do
          let(:container) { default_organization_group }

          it 'checks the subtree of the group' do
            expect(impact).to have_attributes(projects_in_scope_count: 1, violating_count: 1)
          end
        end
      end

      context 'on a self-managed instance' do
        it 'checks every project of the organization' do
          expect(impact).to have_attributes(projects_in_scope_count: 1, violating_count: 1, complete: true)
        end
      end
    end

    context 'when the user has run too many analyses' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:govern_policy_impact, scope: { user: current_user }).and_return(true)
      end

      it 'is rate limited without checking any project', :aggregate_failures do
        expect(Govern::PolicyEngine::Impact::Analysis).not_to receive(:new)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:rate_limited)
      end

      context 'with an unavailable analysis, which reads nothing' do
        let(:params) { { rules: [setting_rule], scope_rego: 'package gitlab.scope' } }

        it 'is not counted against the limit' do
          expect(service.execute).to be_success
        end
      end
    end

    shared_examples 'an invalid request' do |message|
      it 'returns an invalid error without checking any project', :aggregate_failures do
        expect(Govern::PolicyEngine::Impact::Analysis).not_to receive(:new)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:invalid)
        expect(result.message).to match(message)
      end
    end

    context 'without rules' do
      let(:params) { { rules: [] } }

      it_behaves_like 'an invalid request', 'At least one rule is required'
    end

    context 'with rules that are not a list' do
      let(:params) { { rules: 'package governance' } }

      it_behaves_like 'an invalid request', 'At least one rule is required'
    end

    context 'with a rule that is not an object' do
      let(:params) { { rules: [setting_rule, 'package governance'] } }

      it_behaves_like 'an invalid request', 'rule 1: expected an object with a type'
    end

    context 'with a setting rule missing its setting name' do
      let(:params) { { rules: [{ 'type' => 'setting_validation', 'value' => { 'value' => true } }] } }

      it_behaves_like 'an invalid request', 'rule 0: setting_validation rule requires a setting name'
    end

    context 'with a setting value the trigger schema refuses' do
      let(:params) do
        { rules: [{ 'type' => 'setting_validation', 'value' => { 'setting' => 'visibility', 'value' => 'secret' } }] }
      end

      it_behaves_like 'an invalid request', /rules\[0\] is invalid/
    end

    context 'with a tool call pattern over the policy engine regex size limit' do
      let(:params) do
        { rules: [{ 'type' => 'ai_tool_call_control',
                    'value' => { 'target' => 'file', 'operations' => ['read'], 'path_patterns' => ['\\w{5}'] } }] }
      end

      it_behaves_like 'an invalid request', Regexp.new(Regexp.escape(
        %(rule 0: pattern in path_patterns is over the policy engine's compiled regex size limit: "\\\\w{5}")
      ))
    end

    context 'when the policy engine faults while checking a tool call pattern' do
      let(:params) do
        { rules: [{ 'type' => 'ai_tool_call_control',
                    'value' => { 'target' => 'command', 'blocked_patterns' => ['npm publish'] } }] }
      end

      before do
        allow(Gitlab::PolicyStore::RegoValidator).to receive(:unsupported_regexes)
          .and_raise(Gitlab::PolicyStore::EngineError, 'engine unavailable')
      end

      it 'tracks the fault and returns an engine error', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Gitlab::PolicyStore::EngineError), organization_id: organization.id)

        result = service.execute

        expect(result).to be_error
        expect(result.reason).to eq(:engine_error)
        expect(result.message).to eq('engine unavailable')
      end
    end

    context 'with a scope that is not an object, which the transpiler would read as unscoped' do
      let(:params) { { rules: [setting_rule], policy_scope: 'all' } }

      it_behaves_like 'an invalid request', 'policy_scope must be a hash'
    end

    context 'with a scope the store would refuse' do
      let(:params) { { rules: [setting_rule], policy_scope: { 'projects' => { 'including' => 'all' } } } }

      it_behaves_like 'an invalid request', /policy_scope carries a criterion that is not a list of ids/
    end

    context 'with both a policy_scope and a scope_rego' do
      let(:params) do
        { rules: [setting_rule], policy_scope: { 'projects' => {} }, scope_rego: 'package gitlab.scope' }
      end

      it_behaves_like 'an invalid request', 'Only one of policy_scope or scope_rego can be provided'
    end

    context 'with symbol keys, as the GraphQL layer hands them over' do
      let(:params) do
        { rules: [{ type: 'setting_validation', value: { setting: 'only_allow_merge_if_pipeline_succeeds',
                                                         value: true } }] }
      end

      it 'reads them the same way' do
        expect(impact).to have_attributes(projects_in_scope_count: 3, violating_count: 2)
      end
    end
  end
end
