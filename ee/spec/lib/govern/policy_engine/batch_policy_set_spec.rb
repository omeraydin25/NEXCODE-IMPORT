# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::BatchPolicySet, feature_category: :security_policy_management do
  let_it_be(:group_organization) { create(:organization) }
  let_it_be(:parent) { create(:group, organization: group_organization) }
  let_it_be(:group) { create(:group, parent: parent, organization: group_organization) }
  let_it_be(:other_group) { create(:group, organization: group_organization) }
  let_it_be(:project) { create(:project, group: group, organization: group_organization) }
  let_it_be(:other_project) { create(:project, group: other_group, organization: group_organization) }

  # A fresh record per example: the organization caches its settings.
  let(:organization) { ::Organizations::Organization.find(group_organization.id) }
  let(:trigger) { 'project.scheduled_settings_drift_check' }
  let(:rules) { [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => "package governance\n" }] }

  subject(:policy_set) { described_class.new(organization: organization, projects: [project, other_project]) }

  include_context 'with the policy store experiment active'

  before do
    opt_organization_into_policy_store!(organization)
    opt_root_group_into_policy_store!(parent)
    opt_root_group_into_policy_store!(other_group)
  end

  def policy(*traits, **attributes)
    defaults = { organization: organization, trigger_type: trigger, rules: rules }

    create(:govern_policy, *traits, defaults.merge(attributes))
  end

  def ids_for(subject_project)
    policy_set.for(project: subject_project, trigger: trigger).pluck(:id)
  end

  it 'gives each project the same set PolicySet reads for it, reading the store once', :aggregate_failures do
    policy(:without_namespace)
    policy(namespace: parent)
    policy(namespace: group)
    policy(namespace: other_group)
    policy(namespace: create(:group, organization: organization))
    policy(:without_namespace, lifecycle_state: :disabled)
    policy(:without_namespace, trigger_type: 'project.after_transfer')

    expected = [project, other_project].index_with do |subject_project|
      Govern::PolicyEngine::PolicySet.for(project: subject_project, trigger: trigger)
    end

    expect(::Gitlab::PolicyStore).to receive(:list).once.and_call_original

    expected.each do |subject_project, policies|
      expect(policy_set.for(project: subject_project, trigger: trigger)).to match_array(policies)
    end
  end

  it 'leaves out the policies of a container that has not opted in', :aggregate_failures do
    ::Organizations::OrganizationSetting.for(organization.id).update!(policy_store_experiment_enabled: false)
    ::NamespaceSetting.find_by!(namespace_id: other_group.id).update!(policy_store_experiment_enabled: false)
    policy(:without_namespace)
    policy(namespace: other_group)
    from_subgroup = policy(namespace: group)

    expect(ids_for(project)).to eq([from_subgroup.id])
    expect(ids_for(other_project)).to be_empty
    expect(policy_set.applies_to?(project: project, trigger: trigger)).to be(true)
    expect(policy_set.applies_to?(project: other_project, trigger: trigger)).to be(false)
  end

  context 'when the batch holds more policies than one store page' do
    before do
      stub_const('Govern::PolicyEngine::PolicySet::EVALUATION_LIMIT', 1)
    end

    it 'reads every page, and fails closed only for the project over the evaluation limit', :aggregate_failures do
      policy(namespace: group)
      policy(namespace: parent)
      from_other_group = policy(namespace: other_group)

      expect { ids_for(project) }
        .to raise_error(Govern::PolicyEngine::PolicySet::TooManyPolicies, /more than 1 active/)
      expect(ids_for(other_project)).to eq([from_other_group.id])
    end

    it 'reads a policy once when an earlier one is activated between page reads' do
      stub_const('Govern::PolicyEngine::PolicySet::EVALUATION_LIMIT', 3)
      activated = policy(namespace: other_group, lifecycle_state: :disabled)
      from_group = Array.new(3) { policy(namespace: group) }
      policy(namespace: other_group)

      allow(::Gitlab::PolicyStore).to receive(:list).and_wrap_original do |original, **args|
        original.call(**args).tap do
          Govern::Policy.id_in(activated.id).update_all(lifecycle_state: :active) if args[:offset] == 0
        end
      end

      expect(ids_for(project)).to eq(from_group.map(&:id))
    end

    it 'fails closed for every project past the store offset limit, without reading again', :aggregate_failures do
      stub_const('Gitlab::PolicyStore::Ports::PolicyRepository::MAX_OFFSET', 0)
      policy(namespace: group)
      policy(namespace: other_group)

      expect(::Gitlab::PolicyStore).to receive(:list).once.and_call_original

      [project, other_project].each do |subject_project|
        expect(policy_set.applies_to?(project: subject_project, trigger: trigger)).to be(true)
        expect { ids_for(subject_project) }
          .to raise_error(Govern::PolicyEngine::PolicySet::TooManyPolicies, /policy store offset limit/)
      end
    end
  end

  it 'raises for a policy that has no rule program only for the projects it applies to', :aggregate_failures do
    # Validation refuses such a policy, so this stands for a row written before it did.
    policy(namespace: group).update_column(:rules, [{ 'type' => 'custom', 'value' => 'package governance' }])
    from_other_group = policy(namespace: other_group)

    expect { ids_for(project) }
      .to raise_error(Govern::PolicyEngine::PolicySet::InvalidPolicy, /no compiled rego/)
    expect(ids_for(other_project)).to eq([from_other_group.id])
  end
end
