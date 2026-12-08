# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::LinkedGroups::CreateService, :saas, feature_category: :organization do
  # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- Needed to test creation from the default org
  let_it_be(:default_organization) { create(:organization, :default) }
  # rubocop:enable Gitlab/RSpec/AvoidCreateDefaultOrganization

  let_it_be(:owner) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be_with_reload(:group) do
    create(:group, organization: default_organization, owners: owner, developers: developer)
  end

  let(:current_user) { owner }

  subject(:result) { described_class.new(group: group, current_user: current_user).execute }

  before do
    stub_organization_release(org_linked_group: true)
  end

  describe '#execute' do
    it 'creates an active Organization and links the group to it' do
      expect { result }.to change { Organizations::Organization.count }.by(1)
        .and change { Organizations::LinkedGroup.count }.by(1)

      organization = result.payload[:organization]

      expect(result).to be_success
      expect(organization.reload).to be_active
      expect(organization.name).to eq(group.name)
      expect(organization.path).to eq(group.path)
      expect(::Organizations::OrganizationUser.owner?(organization, owner)).to be(true)
      expect(organization.organization_linked_group.group).to eq(group)
    end

    it 'leaves the group in the default organization' do
      result

      expect(group.reload.organization).to eq(default_organization)
    end

    context 'when the group is internal' do
      let_it_be_with_reload(:group) { create(:group, :internal, organization: default_organization, owners: owner) }

      it 'creates a private Organization' do
        expect(result.payload[:organization].visibility_level).to eq(Gitlab::VisibilityLevel::PRIVATE)
      end
    end

    context 'when the group is public' do
      let_it_be_with_reload(:group) { create(:group, :public, organization: default_organization, owners: owner) }

      it 'creates a public Organization' do
        expect(result.payload[:organization].visibility_level).to eq(Gitlab::VisibilityLevel::PUBLIC)
      end
    end

    context 'when the group path is reserved for organizations' do
      let_it_be_with_reload(:group) do
        create(:group, path: 'badges', organization: default_organization, owners: owner)
      end

      it 'falls back to a path derived from the group id' do
        expect(result).to be_success
        expect(result.payload[:organization].path).to eq("organization-#{group.id}")
      end
    end

    context 'when the group is already linked to another Organization' do
      before do
        create(:organization_linked_group, group: group)
      end

      it 'creates no Organization' do
        expect { result }.not_to change { Organizations::Organization.count }

        expect(result).to be_error
        expect(result.reason).to eq(:organization_not_created)
      end
    end

    context 'when another request links the group first' do
      before do
        allow_next_instance_of(Organizations::CreateService) do |service|
          allow(service).to receive(:execute).and_raise(ActiveRecord::RecordNotUnique)
        end
      end

      it 'returns an error' do
        expect(result).to be_error
        expect(result.reason).to eq(:group_already_linked)
      end
    end

    context 'when the release flag is disabled' do
      before do
        stub_organization_release(org_linked_group: false)
      end

      it 'returns an error' do
        expect { result }.not_to change { Organizations::Organization.count }

        expect(result.reason).to eq(:disabled)
      end
    end

    context 'when the user cannot administer the group' do
      let(:current_user) { developer }

      it 'returns an error' do
        expect { result }.not_to change { Organizations::Organization.count }

        expect(result.reason).to eq(:insufficient_permissions)
      end
    end

    context 'when the group is a subgroup' do
      let_it_be(:subgroup) { create(:group, parent: group, organization: default_organization) }

      subject(:result) { described_class.new(group: subgroup, current_user: owner).execute }

      it 'returns an error' do
        expect(result.reason).to eq(:not_root_group)
      end
    end

    context 'when the group is not in the default organization' do
      let_it_be(:group) { create(:group, organization: create(:organization), owners: owner) }

      it 'returns an error' do
        expect(result.reason).to eq(:not_in_default_organization)
      end
    end
  end
end
