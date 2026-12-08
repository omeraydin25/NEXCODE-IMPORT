# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::Policy, feature_category: :security_policy_management do
  subject(:policy) { build(:govern_policy) }

  describe 'associations' do
    it { is_expected.to belong_to(:organization).required }
    it { is_expected.to belong_to(:namespace).optional }
    it { is_expected.to have_many(:enforcements).inverse_of(:policy) }
    it { is_expected.to have_many(:evaluations).inverse_of(:policy) }
    it { is_expected.to have_many(:violations).inverse_of(:policy) }
  end

  describe 'enums' do
    it 'defines the policy triggers' do
      is_expected.to define_enum_for(:trigger_type)
        .with_values(
          deployment_requested: 0, environment_advanced: 1, deployment_promoted: 2,
          'project.before_settings_update': 3, 'project.scheduled_settings_drift_check': 4, 'project.after_create': 5,
          'project.after_transfer': 6, 'ai_agent.before_tool_call': 7
        ).with_prefix
    end

    it { is_expected.to define_enum_for(:mode).with_values(audit: 0, warn: 1, enforce: 2).with_prefix }
    it { is_expected.to define_enum_for(:lifecycle_state).with_values(active: 0, disabled: 1) }

    Gitlab::PolicyStore::Ports::PolicyRepository::ENUMERATED_ATTRIBUTES.each do |attribute, vocabulary|
      it "keeps the #{attribute} enum and the policy store vocabulary in step" do
        expect(described_class.public_send(attribute.to_s.pluralize).keys).to eq(vocabulary)
      end
    end
  end

  describe 'validations' do
    let_it_be_with_reload(:persisted_policy) { create(:govern_policy) }

    it { is_expected.to validate_presence_of(:trigger_type) }
    it { is_expected.to validate_numericality_of(:version).only_integer.is_greater_than(0) }
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(255) }
    it { is_expected.to validate_uniqueness_of(:name).scoped_to([:organization_id, :namespace_id]) }
    it { is_expected.to validate_length_of(:description).is_at_most(4096) }
    it { is_expected.to validate_length_of(:scope_rego).is_at_most(4096) }

    describe 'rules' do
      it 'is valid with a compiled rule' do
        policy.rules = [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => 'package governance' }]

        expect(policy).to be_valid
      end

      it 'is invalid when rules is not an array', :aggregate_failures do
        policy.rules = { 'type' => 'custom' }

        expect(policy).not_to be_valid
        expect(policy.errors[:rules]).to be_present
      end

      it 'is invalid when a rule has no type', :aggregate_failures do
        policy.rules = [{ 'rego' => 'package governance' }]

        expect(policy).not_to be_valid
        expect(policy.errors[:rules]).to be_present
      end

      it 'is invalid when a rule has no rego', :aggregate_failures do
        policy.rules = [{ 'type' => 'custom' }]

        expect(policy).not_to be_valid
        expect(policy.errors[:rules]).to be_present
      end

      it 'is invalid when a rule has a blank rego', :aggregate_failures do
        policy.rules = [{ 'type' => 'custom', 'rego' => '' }]

        expect(policy).not_to be_valid
        expect(policy.errors[:rules]).to be_present
      end

      it 'is invalid when a rule has a non-String rego', :aggregate_failures do
        policy.rules = [{ 'type' => 'custom', 'rego' => 42 }]

        expect(policy).not_to be_valid
        expect(policy.errors[:rules]).to be_present
      end

      it 'is invalid when a rule carries an attribute outside type, value, and rego', :aggregate_failures do
        policy.rules = [{ 'type' => 'custom', 'rego' => 'package governance', 'extra' => 'nope' }]

        expect(policy).not_to be_valid
        expect(policy.errors[:rules]).to be_present
      end
    end

    describe 'violation_details' do
      it 'is valid with a path and an optional expected value' do
        policy.violation_details = [{ 'path' => 'project.archived', 'expected' => false }, { 'path' => 'project.id' }]

        expect(policy).to be_valid
      end

      it 'is valid when not derived yet' do
        policy.violation_details = nil

        expect(policy).to be_valid
      end

      where(:detail) do
        [
          [{ 'expected' => true }],
          [{ 'path' => '' }],
          [{ 'path' => 'project.archived', 'expected' => nil }],
          [{ 'path' => 'project.archived', 'operator' => 'eq' }]
        ]
      end

      with_them do
        it 'is invalid', :aggregate_failures do
          policy.violation_details = [detail]

          expect(policy).not_to be_valid
          expect(policy.errors[:violation_details]).to be_present
        end
      end
    end

    it { is_expected.to be_valid }

    it 'applies the defaults from the schema' do
      expect(policy).to have_attributes(version: 1, mode: 'warn', lifecycle_state: 'active', rules: [])
    end

    context 'when the organization does not match the owning namespace' do
      subject(:policy) { build(:govern_policy, organization: create(:organization)) }

      it 'is invalid', :aggregate_failures do
        expect(policy).not_to be_valid
        expect(policy.errors[:organization_id]).to include("must match the owning namespace's organization")
      end
    end

    # Assigning an unsaved association writes nil over nil, so neither foreign key is dirty
    # and only new_record? brings the comparison in.
    context 'when a new policy is built with an unsaved organization' do
      subject(:policy) { build(:govern_policy, organization: build(:organization)) }

      it 'is invalid even though neither column changed', :aggregate_failures do
        expect(policy).not_to be_valid
        expect(policy.errors[:organization_id]).to include("must match the owning namespace's organization")
      end
    end

    context 'when a persisted policy moves to a namespace another organization owns' do
      it 'is invalid', :aggregate_failures do
        persisted_policy.namespace = create(:group, organization: create(:organization))

        expect(persisted_policy).not_to be_valid
        expect(persisted_policy.errors[:organization_id])
          .to include("must match the owning namespace's organization")
      end
    end

    context 'when a persisted policy moves to another organization' do
      it 'is invalid', :aggregate_failures do
        persisted_policy.organization = create(:organization)

        expect(persisted_policy).not_to be_valid
        expect(persisted_policy.errors[:organization_id])
          .to include("must match the owning namespace's organization")
      end
    end

    context 'when a persisted policy changes neither its namespace nor its organization' do
      it 'skips the comparison, leaving an already inconsistent row valid' do
        persisted_policy.update_column(:organization_id, create(:organization).id)
        persisted_policy.name = 'Renamed policy'

        expect(persisted_policy).to be_valid
      end
    end

    context 'when the policy has no namespace' do
      subject(:policy) { build(:govern_policy, :without_namespace) }

      it { is_expected.to be_valid }

      it 'rejects a second organization-wide policy of the same name', :aggregate_failures do
        existing = create(:govern_policy, :without_namespace)
        duplicate = build(:govern_policy, :without_namespace,
          organization: existing.organization, name: existing.name)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:name]).to include('has already been taken')
      end

      it 'allows a group-owned policy of the same name in the same organization' do
        existing = create(:govern_policy, :without_namespace)
        group = create(:group, organization: existing.organization)
        group_owned = build(:govern_policy, namespace: group, name: existing.name)

        expect(group_owned).to be_valid
      end
    end

    context 'when the policy belongs to a group' do
      let_it_be(:organization) { create(:organization) }
      let_it_be(:group) { create(:group, organization: organization) }

      subject(:policy) { build(:govern_policy, namespace: group) }

      it { is_expected.to be_valid }

      it 'rejects a second policy of the same name in the same group', :aggregate_failures do
        existing = create(:govern_policy, namespace: group)
        duplicate = build(:govern_policy, namespace: group, name: existing.name)

        expect(duplicate).not_to be_valid
        expect(duplicate.errors[:name]).to include('has already been taken')
      end

      it 'allows policies with the same name in different groups' do
        existing = create(:govern_policy, namespace: group)
        sibling_group = create(:group, organization: organization)
        sibling_policy = build(:govern_policy, namespace: sibling_group, name: existing.name)

        expect(sibling_policy).to be_valid
      end

      it 'allows an organization-wide policy of the same name' do
        existing = create(:govern_policy, namespace: group)
        org_policy = build(:govern_policy, :without_namespace, organization: organization, name: existing.name)

        expect(org_policy).to be_valid
      end
    end

    it 'enforces name uniqueness in the database within the same namespace' do
      existing = create(:govern_policy)
      duplicate = build(:govern_policy, namespace: existing.namespace, name: existing.name)

      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'allows duplicate names in different namespaces at the database level' do
      existing = create(:govern_policy)
      sibling_group = create(:group, organization: existing.organization)
      sibling_policy = build(:govern_policy, namespace: sibling_group, name: existing.name)

      expect { sibling_policy.save!(validate: false) }.not_to raise_error
    end

    it 'enforces uniqueness for organization-wide policies at the database level via NULLS NOT DISTINCT' do
      existing = create(:govern_policy, :without_namespace)
      duplicate = build(:govern_policy, :without_namespace,
        organization: existing.organization, name: existing.name)

      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe '.for_organization' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:organization_policy) { create(:govern_policy, :without_namespace, organization: organization) }

    it 'returns only the policies of the given organization' do
      create(:govern_policy, :without_namespace, organization: create(:organization))

      expect(described_class.for_organization(organization.id)).to contain_exactly(organization_policy)
    end

    it 'includes disabled policies' do
      disabled = create(:govern_policy, :without_namespace,
        organization: organization, lifecycle_state: :disabled)

      expect(described_class.for_organization(organization.id)).to include(disabled)
    end
  end

  describe '.for_namespace' do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_policy) { create(:govern_policy, namespace: group) }

    it 'returns only the policies of the given namespace' do
      create(:govern_policy, namespace: create(:group, organization: group.organization))

      expect(described_class.for_namespace(group.id)).to contain_exactly(group_policy)
    end

    it 'returns organization-wide policies when passed nil' do
      org_policy = create(:govern_policy, :without_namespace, organization: group.organization)

      expect(described_class.for_namespace(nil)).to contain_exactly(org_policy)
    end
  end

  describe '.for_trigger_type' do
    let_it_be(:requested) { create(:govern_policy, trigger_type: :deployment_requested) }

    it 'returns only the policies for the given trigger' do
      create(:govern_policy, trigger_type: :deployment_promoted)

      expect(described_class.for_trigger_type(:deployment_requested)).to contain_exactly(requested)
    end

    it 'includes disabled policies' do
      disabled = create(:govern_policy, trigger_type: :deployment_requested, lifecycle_state: :disabled)

      expect(described_class.for_trigger_type(:deployment_requested)).to include(disabled)
    end
  end

  describe '.for_lifecycle_state' do
    let_it_be(:active) { create(:govern_policy) }

    it 'returns only the policies in the given lifecycle state' do
      create(:govern_policy, lifecycle_state: :disabled)

      expect(described_class.for_lifecycle_state(:active)).to contain_exactly(active)
    end

    it 'excludes policies in a different lifecycle state' do
      disabled = create(:govern_policy, lifecycle_state: :disabled)

      expect(described_class.for_lifecycle_state(:disabled)).to contain_exactly(disabled)
    end

    it 'returns no policies for nil, since nil can never match the NOT NULL column' do
      expect(described_class.for_lifecycle_state(nil)).to be_empty
    end

    it 'returns no policies for a value outside the enum, rather than raising' do
      expect(described_class.for_lifecycle_state('not_a_real_state')).to be_empty
    end
  end

  describe '.evaluation_candidates' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:group) { create(:group, organization: organization) }
    let_it_be(:policy) { create(:govern_policy, namespace: group, trigger_type: :deployment_requested) }

    it 'returns the named namespaces\' active policies for the trigger, oldest first' do
      newer = create(:govern_policy, namespace: group, trigger_type: :deployment_requested)
      create(:govern_policy, namespace: group, trigger_type: :deployment_promoted)
      create(:govern_policy, namespace: group, trigger_type: :deployment_requested, lifecycle_state: :disabled)
      create(:govern_policy, trigger_type: :deployment_requested)

      candidates = described_class.evaluation_candidates(
        organization_id: organization.id, trigger_type: :deployment_requested, namespace_ids: [group.id])

      expect(candidates).to eq([policy, newer])
    end

    it 'includes organization-wide policies together with the named namespaces' do
      without_namespace = create(:govern_policy, :without_namespace,
        organization: organization, trigger_type: :deployment_requested)

      candidates = described_class.evaluation_candidates(
        organization_id: organization.id, trigger_type: :deployment_requested, namespace_ids: [group.id])

      expect(candidates).to contain_exactly(policy, without_namespace)
    end

    # A group-authored policy must never enforce outside its subtree: a caller
    # that does not name the namespace does not receive its policies.
    it 'returns only organization-wide policies when no namespaces are named' do
      without_namespace = create(:govern_policy, :without_namespace,
        organization: organization, trigger_type: :deployment_requested)

      candidates = described_class.evaluation_candidates(
        organization_id: organization.id, trigger_type: :deployment_requested)

      expect(candidates).to contain_exactly(without_namespace)
    end

    it 'excludes namespaces the caller did not name' do
      other_group = create(:group, organization: organization)
      create(:govern_policy, namespace: other_group, trigger_type: :deployment_requested)

      candidates = described_class.evaluation_candidates(
        organization_id: organization.id, trigger_type: :deployment_requested, namespace_ids: [group.id])

      expect(candidates).to eq([policy])
    end

    it 'returns policies for every named namespace, not only the first' do
      other_group = create(:group, organization: organization)
      other_group_policy = create(:govern_policy, namespace: other_group, trigger_type: :deployment_requested)

      candidates = described_class.evaluation_candidates(
        organization_id: organization.id, trigger_type: :deployment_requested,
        namespace_ids: [group.id, other_group.id])

      expect(candidates).to contain_exactly(policy, other_group_policy)
    end

    it 'fetches one past EVALUATION_LIMIT, so the caller can detect truncation' do
      stub_const('Govern::Policy::EVALUATION_LIMIT', 1)
      create(:govern_policy, namespace: group, trigger_type: :deployment_requested)
      create(:govern_policy, namespace: group, trigger_type: :deployment_requested)

      candidates = described_class.evaluation_candidates(
        organization_id: organization.id, trigger_type: :deployment_requested, namespace_ids: [group.id])

      expect(candidates.size).to eq(2)
    end
  end

  # Outside the 'validations' block to avoid the let_it_be cross-DB FK issue.
  describe 'policy_scope schema validation' do
    it 'is valid with a well-formed scope' do
      policy.policy_scope = { 'projects' => { 'including' => [1, { 'id' => 2 }] }, 'match_mode' => 'all' }

      expect(policy).to be_valid
    end

    it 'is valid when nil (no scope = applies everywhere)' do
      policy.policy_scope = nil

      expect(policy).to be_valid
    end

    it 'coerces a numeric string id to an integer before validation' do
      policy.policy_scope = { 'projects' => { 'including' => ['42', { 'id' => '7' }] } }

      expect(policy).to be_valid
      expect(policy.policy_scope).to eq({ 'projects' => { 'including' => [42, { 'id' => 7 }] } })
    end

    it 'coerces ids in every id list', :aggregate_failures do
      policy.policy_scope = {
        'compliance_frameworks' => ['1'],
        'projects' => { 'excluding' => ['2', { 'type' => 'personal' }] },
        'groups' => { 'including' => [{ 'id' => '3' }], 'excluding' => ['4'] },
        'exposure' => { 'including' => ['042'] }
      }

      expect(policy).to be_valid
      expect(policy.policy_scope).to eq({
        'compliance_frameworks' => [1],
        'projects' => { 'excluding' => [2, { 'type' => 'personal' }] },
        'groups' => { 'including' => [{ 'id' => 3 }], 'excluding' => [4] },
        'exposure' => { 'including' => [42] }
      })
    end

    it 'leaves an unknown dimension key uncoerced, so the schema rejects it', :aggregate_failures do
      policy.policy_scope = { 'groups' => { 'unknown' => ['1'] } }

      expect(policy).not_to be_valid
      expect(policy.policy_scope).to eq({ 'groups' => { 'unknown' => ['1'] } })
      expect(policy.errors[:policy_scope]).to be_present
    end

    it 'leaves a non-list including value uncoerced, so the schema rejects it', :aggregate_failures do
      policy.policy_scope = { 'groups' => { 'including' => '1' } }

      expect(policy).not_to be_valid
      expect(policy.policy_scope).to eq({ 'groups' => { 'including' => '1' } })
      expect(policy.errors[:policy_scope]).to be_present
    end

    it 'coerces ids in a symbol-keyed scope' do
      policy.policy_scope = { projects: { including: ['5', { id: '6' }] } }

      expect(policy).to be_valid
      expect(policy.policy_scope).to eq({ 'projects' => { 'including' => [5, { 'id' => 6 }] } })
    end

    it 'leaves the assigned hash untouched, even when frozen' do
      scope = { 'projects' => { 'including' => ['42'].freeze }.freeze }.freeze
      policy.policy_scope = scope

      expect(policy).to be_valid
      expect(scope).to eq({ 'projects' => { 'including' => ['42'] } })
    end

    where(:id) { [' 42', '4 2', '4.2', '', '-1', '0', 0, -1, 2**63, (2**63).to_s] }

    with_them do
      it 'rejects an id that is not a positive bigint', :aggregate_failures do
        policy.policy_scope = { 'projects' => { 'including' => [id] } }

        expect(policy).not_to be_valid
        expect(policy.errors[:policy_scope]).to be_present
      end
    end

    it 'is invalid when a project id is a non-numeric string', :aggregate_failures do
      policy.policy_scope = { 'projects' => { 'including' => ['abc'] } }

      expect(policy).not_to be_valid
      expect(policy.errors[:policy_scope]).to be_present
    end

    it 'is invalid with an unknown top-level key', :aggregate_failures do
      policy.policy_scope = { 'unknown_key' => true }

      expect(policy).not_to be_valid
      expect(policy.errors[:policy_scope]).to be_present
    end

    it 'is invalid with a bad match_mode value', :aggregate_failures do
      policy.policy_scope = { 'match_mode' => 'invalid' }

      expect(policy).not_to be_valid
      expect(policy.errors[:policy_scope]).to be_present
    end

    it 'is invalid when an id list exceeds the 100-item cap', :aggregate_failures do
      policy.policy_scope = { 'projects' => { 'including' => (1..101).to_a } }

      expect(policy).not_to be_valid
      expect(policy.errors[:policy_scope]).to be_present
    end

    it 'accepts empty objects and null entries in an id list' do
      policy.policy_scope = { 'projects' => { 'including' => [1, {}, nil, { 'id' => 2 }] } }

      expect(policy).to be_valid
    end

    it 'accepts the excluding list with type filters' do
      policy.policy_scope = {
        'projects' => { 'excluding' => [{ 'type' => 'personal' }, { 'type' => 'archived' }, 42] }
      }

      expect(policy).to be_valid
    end
  end

  describe 'actions schema validation' do
    it 'is valid with a well-formed action' do
      policy.actions = [{ 'type' => 'block', 'value' => { 'message' => 'Blocked by policy' } }]

      expect(policy).to be_valid
    end

    it 'is invalid when nil because the column is NOT NULL', :aggregate_failures do
      policy.actions = nil

      expect(policy).not_to be_valid
      expect(policy.errors[:actions]).to be_present
    end

    it 'is invalid when an action has an unknown field', :aggregate_failures do
      policy.actions = [{ 'type' => 'block', 'unknown_field' => true }]

      expect(policy).not_to be_valid
      expect(policy.errors[:actions]).to be_present
    end

    it 'is invalid when an action is missing the required type', :aggregate_failures do
      policy.actions = [{ 'value' => { 'message' => 'no type' } }]

      expect(policy).not_to be_valid
      expect(policy.errors[:actions]).to be_present
    end

    it 'is invalid when actions is not an array', :aggregate_failures do
      policy.actions = { 'type' => 'block' }

      expect(policy).not_to be_valid
      expect(policy.errors[:actions]).to be_present
    end
  end

  describe 'will_save_change_to guard' do
    it 'lets a name-only update pass even when the stored scope is schema-invalid', :aggregate_failures do
      # A legacy document that the strict schema would now reject (string id
      # inside a bare array for groups, and 'projects' => 'all').
      policy.policy_scope = { 'projects' => 'all', 'groups' => [{ 'id' => 1 }] }
      policy.changes_applied

      policy.policy_scope_will_change!
      expect(policy).not_to be_valid

      policy.clear_changes_information
      policy.policy_scope = { 'projects' => 'all', 'groups' => [{ 'id' => 1 }] }
      policy.changes_applied
      policy.name = 'renamed'

      expect(policy).to be_valid
    end

    it 're-validates scope when the scope column itself changes', :aggregate_failures do
      policy.changes_applied

      policy.policy_scope = { 'unknown_key' => true }

      expect(policy).not_to be_valid
      expect(policy.errors[:policy_scope]).to be_present
    end
  end
end
