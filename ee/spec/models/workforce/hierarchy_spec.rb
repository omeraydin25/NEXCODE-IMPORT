# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Hierarchy, feature_category: :value_stream_management do
  describe 'associations' do
    it { is_expected.to belong_to(:integration).class_name('Integrations::Workday').required }
    it { is_expected.to belong_to(:group).optional }
    it { is_expected.to belong_to(:organization).class_name('Organizations::Organization').optional }
    it { is_expected.to have_many(:people).class_name('Workforce::Person') }
    it { is_expected.to have_many(:units).class_name('Workforce::Unit') }
    it { is_expected.to have_many(:unit_memberships).class_name('Workforce::UnitMembership') }
  end

  describe 'validations' do
    it 'accepts a group-level tenant' do
      expect(build(:workforce_hierarchy)).to be_valid
    end

    it 'accepts an instance-level tenant' do
      expect(build(:workforce_hierarchy, :instance_level)).to be_valid
    end

    it 'rejects a subgroup as the tenant' do
      hierarchy = build(:workforce_hierarchy, group: create(:group, parent: create(:group)))

      expect(hierarchy).not_to be_valid
      expect(hierarchy.errors[:group]).to include('must be a top level Group')
    end

    it 'rejects a hierarchy with no tenant' do
      hierarchy = build(:workforce_hierarchy, group: nil)

      expect(hierarchy).not_to be_valid
      expect(hierarchy.errors[:base]).to include('Exactly one of group_id, organization_id must be present')
    end

    it 'rejects a hierarchy with both a group and an organization' do
      hierarchy = build(:workforce_hierarchy, organization: create(:organization))

      expect(hierarchy).not_to be_valid
      expect(hierarchy.errors[:base]).to include('Exactly one of group_id, organization_id must be present')
    end
  end

  describe 'tenant uniqueness' do
    it 'rejects a second hierarchy for the same group' do
      group = create(:group)
      create(:workforce_hierarchy, group: group)

      # A group has one Workday integration, so the second hierarchy needs another group's.
      expect do
        create(:workforce_hierarchy, group: group, integration: create(:workday_integration))
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'rejects a second hierarchy for the same organization' do
      organization = create(:organization)
      create(:workforce_hierarchy, :instance_level, organization: organization)

      expect do
        create(:workforce_hierarchy, :instance_level, organization: organization)
      end.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe '.for_groups' do
    let_it_be(:hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }

    it 'returns the hierarchies of the groups' do
      expect(described_class.for_groups([hierarchy.group, create(:group)])).to contain_exactly(hierarchy)
    end
  end

  describe '.with_membership_for' do
    let_it_be(:user) { create(:user) }
    let_it_be(:member_group) { create(:group) }
    let_it_be(:shared_group) { create(:group) }
    let_it_be(:unrelated_group) { create(:group) }
    let_it_be(:member_hierarchy) { create(:workforce_hierarchy, group: member_group) }
    let_it_be(:shared_hierarchy) { create(:workforce_hierarchy, group: shared_group) }
    let_it_be(:unrelated_hierarchy) { create(:workforce_hierarchy, group: unrelated_group) }

    it 'keeps hierarchies of groups the user is a member of or reached by a share, at any access level' do
      member_group.add_guest(user)
      team = create(:group, developers: user)
      create(:group_group_link, shared_group: shared_group, shared_with_group: team,
        group_access: Gitlab::Access::GUEST)

      expect(described_class.with_membership_for(user)).to contain_exactly(member_hierarchy, shared_hierarchy)
    end

    it 'returns nothing for a user without a membership' do
      expect(described_class.with_membership_for(create(:user))).to be_empty
    end

    it 'ignores a pending access request' do
      create(:group_member, :access_request, source: member_group, user: user)

      expect(described_class.with_membership_for(user)).to be_empty
    end

    it 'ignores minimal access' do
      create(:group_member, :minimal_access, source: member_group, user: user)

      expect(described_class.with_membership_for(user)).to be_empty
    end

    it 'ignores a membership of a subgroup' do
      create(:group, parent: member_group).add_maintainer(user)

      expect(described_class.with_membership_for(user)).to be_empty
    end
  end

  describe '.delete_for_tenant' do
    let_it_be(:group_hierarchy) { create(:workforce_hierarchy) }
    let_it_be(:organization_hierarchy) { create(:workforce_hierarchy, :instance_level) }
    let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }

    before do
      stub_const('BatchDeleteDependentAssociations::DEPENDENT_ASSOCIATIONS_BATCH_SIZE', 2)

      # The three memberships share one unit; each brings its own person.
      create_list(:workforce_unit_membership, 3, hierarchy: group_hierarchy,
        unit: create(:workforce_unit, hierarchy: group_hierarchy))
      create(:workforce_unit_membership, unit: create(:workforce_unit, hierarchy: organization_hierarchy))
      create(:workforce_unit_membership, unit: create(:workforce_unit, hierarchy: other_hierarchy))
      create(:workforce_sync_defect, hierarchy: group_hierarchy)
      create(:workforce_sync_defect, hierarchy: other_hierarchy)
    end

    def hierarchy_ids(model)
      model.distinct.pluck(:workforce_hierarchy_id)
    end

    it 'deletes the group hierarchy and its rows, leaving other tenants' do
      described_class.delete_for_tenant(group: group_hierarchy.group)

      expect(described_class.all).to contain_exactly(organization_hierarchy, other_hierarchy)

      [Workforce::Person, Workforce::Unit, Workforce::UnitMembership].each do |model|
        expect(hierarchy_ids(model)).to contain_exactly(organization_hierarchy.id, other_hierarchy.id)
      end
    end

    it 'deletes the defects of the hierarchy, leaving other tenants' do
      expect(Workforce::SyncDefect).to receive(:delete_for_hierarchy).with(group_hierarchy).and_call_original

      described_class.delete_for_tenant(group: group_hierarchy.group)

      expect(Workforce::SyncDefect.pluck(:workforce_hierarchy_id)).to contain_exactly(other_hierarchy.id)
    end

    it 'deletes memberships, then people, then units, one batch at a time' do
      recorder = ActiveRecord::QueryRecorder.new do
        described_class.delete_for_tenant(group: group_hierarchy.group)
      end

      deletes = recorder.log.grep(/\ADELETE FROM "workforce_(unit_memberships|people|units)"/)

      # 3 memberships and 3 people take two batches of 2; the single unit takes one.
      expect(deletes.map { |sql| sql[/workforce_\w+/] }).to eq(%w[
        workforce_unit_memberships workforce_unit_memberships
        workforce_people workforce_people
        workforce_units
      ])
      expect(deletes).to all(include('LIMIT 2'))
    end

    it 'deletes the organization hierarchy and its people, leaving other tenants' do
      described_class.delete_for_tenant(organization: organization_hierarchy.organization)

      expect(described_class.all).to contain_exactly(group_hierarchy, other_hierarchy)

      [Workforce::Person, Workforce::Unit, Workforce::UnitMembership].each do |model|
        expect(hierarchy_ids(model)).to contain_exactly(group_hierarchy.id, other_hierarchy.id)
      end
    end

    it 'does nothing for a group without a hierarchy' do
      expect { described_class.delete_for_tenant(group: create(:group)) }
        .not_to change { [described_class, Workforce::Person, Workforce::Unit, Workforce::UnitMembership].map(&:count) }
    end
  end

  describe '.find_or_create_for_integration!' do
    let_it_be(:integration) { create(:workday_integration, active: false) }

    it 'creates the hierarchy of the integration group once' do
      hierarchy = described_class.find_or_create_for_integration!(integration)

      expect(hierarchy).to have_attributes(integration: integration, group: integration.group)
      expect(described_class.find_or_create_for_integration!(integration)).to eq(hierarchy)
      expect(described_class.count).to eq(1)
    end

    it 'rejects an integration that is not Workday' do
      other_integration = create(:asana_integration, :group, group: create(:group))

      expect { described_class.find_or_create_for_integration!(other_integration) }
        .to raise_error(ActiveRecord::AssociationTypeMismatch)
    end
  end

  describe 'attribute minimisation' do
    it 'stores no email' do
      expect(described_class.column_names).to all(exclude('email'))
    end
  end

  describe 'sync outcome validation' do
    it 'requires a failure reason only when the last sync failed', :aggregate_failures do
      expect(build(:workforce_hierarchy, last_sync_status: :failed, last_sync_failure_reason: :report_empty))
        .to be_valid
      expect(build(:workforce_hierarchy, last_sync_status: :failed)).to be_invalid
      expect(build(:workforce_hierarchy, last_sync_failure_reason: :apply_failed)).to be_invalid
    end
  end
end
