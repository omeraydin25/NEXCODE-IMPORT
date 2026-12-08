# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::PolicySet, feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:parent) { create(:group, organization: organization) }
  let_it_be(:group) { create(:group, parent: parent, organization: organization) }
  let_it_be(:project) { create(:project, group: group, organization: organization) }

  let(:trigger) { 'project.after_create' }
  let(:rules) do
    [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => <<~REGO }]
      package governance

      violation contains msg if {
        input.project.settings.request_access_enabled
        msg := "request access must stay off"
      }
    REGO
  end

  def policy(*traits, **attributes)
    defaults = { organization: organization, trigger_type: trigger, rules: rules }

    create(:govern_policy, *traits, defaults.merge(attributes))
  end

  subject(:policies) { described_class.for(project: project, trigger: trigger) }

  it 'shapes each policy the way the engine takes it, with the merged rule program as policy_rego' do
    record = policy(:without_namespace, mode: :enforce, scope_rego: 'package gitlab.scope',
      scope_dimensions: ['compliance_frameworks'],
      actions: [{ 'type' => 'block', 'value' => { 'message' => 'Not allowed' } }],
      violation_details: [{ 'path' => 'project.settings.request_access_enabled', 'expected' => false }])

    expect(policies).to contain_exactly(
      id: record.id,
      name: record.name,
      version: 1,
      trigger_type: trigger,
      organization_id: organization.id,
      namespace_id: nil,
      mode: 'enforce',
      scope_rego: 'package gitlab.scope',
      scope_dimensions: ['compliance_frameworks'],
      policy_rego: Gitlab::PolicyStore::RuleProgramMerger.new(rules).merge,
      rules: rules,
      actions: [{ 'type' => 'block', 'value' => { 'message' => 'Not allowed' } }],
      violation_details: [{ path: 'project.settings.request_access_enabled', expected: false }]
    )
    expect(policies.first[:policy_rego]).to include('request access must stay off')
  end

  it 'passes an unscoped policy with nil scope fields and empty actions through as they are' do
    policy(:without_namespace, scope_rego: nil, scope_dimensions: nil, actions: [])

    expect(policies.first).to include(scope_rego: nil, scope_dimensions: nil, actions: [])
  end

  it 'returns the organization-wide policies and those of the project\'s ancestor groups' do
    organization_wide = policy(:without_namespace)
    from_parent = policy(namespace: parent)
    from_group = policy(namespace: group)
    policy(namespace: create(:group, organization: organization))

    expect(policies.pluck(:id)).to match_array([organization_wide.id, from_parent.id, from_group.id])
    expect(policies.pluck(:namespace_id)).to match_array([nil, parent.id, group.id])
  end

  context 'with the tool call trigger' do
    let(:trigger) { 'ai_agent.before_tool_call' }

    it 'returns only the policies of the project\'s ancestor groups' do
      from_parent = policy(namespace: parent)
      policy(namespace: create(:group, organization: organization))

      expect(policies.pluck(:id)).to eq([from_parent.id])
    end
  end

  it 'leaves out disabled policies, other triggers and other organizations' do
    active = policy(:without_namespace)
    policy(:without_namespace, lifecycle_state: :disabled)
    policy(:without_namespace, trigger_type: 'project.after_transfer')
    policy(:without_namespace, organization: create(:organization))

    expect(policies.pluck(:id)).to eq([active.id])
  end

  it 'returns no policies for a project outside any group when only group policies exist' do
    policy(namespace: group)
    personal = create(:project, organization: organization)

    expect(described_class.for(project: personal, trigger: trigger)).to be_empty
  end

  it 'fails closed when more policies are active than one evaluation covers' do
    stub_const("#{described_class}::EVALUATION_LIMIT", 1)
    policy(:without_namespace)
    policy(:without_namespace)

    expect { policies }.to raise_error(described_class::TooManyPolicies, /more than 1 active/)
  end

  it 'raises InvalidPolicy, naming the policy, when its rules do not merge into a program' do
    # Validation refuses such rules, so this stands for a row written before it did.
    record = policy(:without_namespace)
    record.update_column(:rules, [{ 'type' => 'custom', 'value' => 'package governance' }])

    expect { policies }
      .to raise_error(described_class::InvalidPolicy, "policy #{record.id}: rule 0 has no compiled rego to merge")
  end

  # The engine refuses a policy without a program as a caller error, so the
  # evaluation fails closed rather than reading the policy as allow.
  it 'hands a policy without rules over with no program' do
    policy(:without_namespace, rules: [])

    expect(policies.first).to include(policy_rego: nil)
  end
end
