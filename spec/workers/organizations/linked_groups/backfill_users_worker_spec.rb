# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::LinkedGroups::BackfillUsersWorker, feature_category: :organization do
  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
  let_it_be(:organization) { create(:organization) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:linked_group) { create(:group, owners: owner, organization: default_organization) }
  let_it_be(:user) { create(:user) }

  before_all do
    linked_group.add_developer(user)
    create(:organization_linked_group, organization: organization, group: linked_group)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [organization.id] }

    it 'adds the members of the linked group to the organization' do
      perform_idempotent_work

      expect(Organizations::OrganizationUser.exists?(organization: organization, user: user)).to be(true)
    end
  end

  it 'does nothing for a missing organization' do
    expect(Organizations::LinkedGroups::BackfillUsersService).not_to receive(:new)

    described_class.new.perform(non_existing_record_id)
  end
end
