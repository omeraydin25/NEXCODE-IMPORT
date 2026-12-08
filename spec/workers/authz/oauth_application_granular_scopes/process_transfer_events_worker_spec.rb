# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::OauthApplicationGranularScopes::ProcessTransferEventsWorker, feature_category: :permissions do
  let_it_be(:old_root) { create(:group) }
  let_it_be(:new_root) { create(:group) }
  let_it_be(:group) { create(:group, parent: new_root) }
  let_it_be(:project) { create(:project, group: new_root) }

  let(:group_event) do
    Groups::GroupTransferedEvent.new(data: {
      group_id: group.id,
      old_root_namespace_id: old_root.id,
      new_root_namespace_id: new_root.id
    })
  end

  let(:project_event) do
    Projects::ProjectTransferedEvent.new(data: {
      project_id: project.id,
      old_namespace_id: old_root.id,
      old_root_namespace_id: old_root.id,
      new_namespace_id: new_root.id,
      new_root_namespace_id: new_root.id
    })
  end

  it 'has the `until_executing` deduplicate strategy' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executing)
  end

  context 'with a group transfer event' do
    let(:event) { group_event }

    it_behaves_like 'subscribes to event'
  end

  context 'with a project transfer event' do
    let(:event) { project_event }

    it_behaves_like 'subscribes to event'
  end

  describe '#handle_event' do
    it 'prunes the applications of the hierarchy the namespace left' do
      expect_next_instance_of(Authz::OauthApplicationGranularScopes::PruneOutsideOwnerService,
        root_namespace_id: old_root.id) do |service|
        expect(service).to receive(:execute)
      end

      described_class.new.handle_event(group_event)
    end

    it 'deletes the scopes on a group transferred out of the owning group' do
      application = create(:oauth_application, :group_owned, owner: old_root)
      grant = create(:oauth_consent_grant, application: application)
      create(:oauth_application_granular_scope, application: application,
        granular_scope: build(:granular_scope, namespace: group, access: :selected_memberships))
      application.reload.save!
      create(:oauth_consent_grant_granular_scope, oauth_consent_grant: grant,
        granular_scope: build(:granular_scope, namespace: group, access: :selected_memberships))

      consume_event(subscriber: described_class, event: group_event)

      expect(application.reload.granular_scopes).to be_empty
      expect(grant.reload.granular_scopes).to be_empty
    end
  end
end
