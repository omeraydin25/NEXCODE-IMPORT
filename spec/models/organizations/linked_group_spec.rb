# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::LinkedGroup, feature_category: :organization do
  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: default_organization) }

  subject(:link) { build(:organization_linked_group, organization: organization, group: group) }

  describe 'associations' do
    it { is_expected.to belong_to(:organization).required.inverse_of(:organization_linked_group) }
    it { is_expected.to belong_to(:group).class_name('::Group').required }

    it 'is reachable from the organization' do
      link.save!

      expect(organization.reload.organization_linked_group).to eq(link)
    end
  end

  describe 'validations' do
    it { is_expected.to be_valid }

    it 'is valid from the factory' do
      expect(build(:organization_linked_group)).to be_valid
    end

    it 'allows one linked group per organization' do
      create(:organization_linked_group, organization: organization)

      expect(link).to be_invalid
      expect(link.errors[:organization]).to include('has already been taken')
    end

    it 'allows one organization per group' do
      create(:organization_linked_group, group: group)

      expect(link).to be_invalid
      expect(link.errors[:group]).to include('is already linked to another organization')
    end

    it 'rejects a subgroup' do
      link.group = create(:group, parent: group)

      expect(link).to be_invalid
      expect(link.errors[:group]).to include('must be a top-level group')
    end

    it 'rejects a group outside the default organization' do
      link.group = create(:group, organization: organization)

      expect(link).to be_invalid
      expect(link.errors[:group]).to include('must be in the default organization')
    end

    it 'rejects the default organization' do
      allow(organization).to receive(:default?).and_return(true)

      expect(link).to be_invalid
      expect(link.errors[:organization]).to include("can't be the default organization")
    end

    it 'rejects an organization that has top-level groups' do
      create(:group, organization: organization)

      expect(link).to be_invalid
      expect(link.errors[:organization]).to include('already has top-level groups')
    end

    it 'keeps a link when its organization gains a top-level group' do
      link.save!
      create(:group, organization: organization)

      expect(link).to be_valid
    end

    it 'refuses a change of group' do
      link.save!
      link.group = create(:group, organization: default_organization)

      expect(link).to be_invalid
      expect(link.errors[:group]).to include('cannot be changed')
    end

    it 'refuses a change of organization' do
      link.save!
      link.organization = create(:organization)

      expect(link).to be_invalid
      expect(link.errors[:organization]).to include('cannot be changed')
    end
  end

  describe 'database constraints' do
    it 'enforces one organization per group' do
      create(:organization_linked_group, group: group)

      expect { link.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'enforces one linked group per organization' do
      create(:organization_linked_group, organization: organization)

      expect { link.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe 'deletion' do
    before do
      link.save!
    end

    it 'cascades from the organization' do
      organization.delete

      expect(described_class.exists?(link.id)).to be(false)
    end

    it 'cascades from the group' do
      group.delete

      expect(described_class.exists?(link.id)).to be(false)
    end
  end

  describe '.linked?' do
    let_it_be_with_reload(:organization) { create(:organization) }

    subject { described_class.linked?(organization) }

    it { is_expected.to be(false) }

    context 'when a top-level group in the default organization is linked' do
      let_it_be_with_reload(:link) { create(:organization_linked_group, organization: organization) }

      it { is_expected.to be(true) }

      context 'when the group has since moved into the organization' do
        before do
          link.group.update_column(:organization_id, organization.id)
        end

        it { is_expected.to be(false) }
      end

      context 'when the group has since moved under another group' do
        before do
          link.group.update_column(:parent_id, create(:group, organization: link.group.organization).id)
        end

        it { is_expected.to be(false) }
      end
    end
  end

  describe '.delete_for_root_group' do
    it 'deletes the link to the group' do
      link.save!
      other = create(:organization_linked_group)

      described_class.delete_for_root_group(group)

      expect(described_class.all).to contain_exactly(other)
    end
  end

  describe '.delete_for_organization' do
    it 'deletes the link of the organization' do
      link.save!
      other = create(:organization_linked_group)

      described_class.delete_for_organization(organization)

      expect(described_class.all).to contain_exactly(other)
    end
  end

  describe '.organization_id_linked_to' do
    it 'returns the id of the organization that links the group' do
      link.save!

      expect(described_class.organization_id_linked_to(group.id)).to eq(organization.id)
    end

    it 'returns nil for a group no organization links' do
      expect(described_class.organization_id_linked_to(create(:group).id)).to be_nil
    end
  end

  describe '.enabled_for?' do
    it 'checks the org_linked_group organization flag with the organization as actor' do
      expect(Organizations::Release).to receive(:enabled?).with(:org_linked_group, organization).and_return(true)

      expect(described_class.enabled_for?(organization)).to be(true)
    end
  end

  describe 'backfill of existing members' do
    it 'enqueues the backfill when a group is linked' do
      expect(Organizations::LinkedGroups::BackfillUsersWorker).to receive(:perform_async).with(organization.id)

      link.save!
    end

    it 'skips the backfill when the link is updated' do
      link.save!

      expect(Organizations::LinkedGroups::BackfillUsersWorker).not_to receive(:perform_async)

      link.update!(updated_at: 1.minute.from_now)
    end

    it 'skips the backfill when the link is removed' do
      link.save!

      expect(Organizations::LinkedGroups::BackfillUsersWorker).not_to receive(:perform_async)

      link.destroy!
    end

    it 'skips the backfill when the organization flag is disabled' do
      stub_organization_release(org_linked_group: false)

      expect(Organizations::LinkedGroups::BackfillUsersWorker).not_to receive(:perform_async)

      link.save!
    end
  end
end
