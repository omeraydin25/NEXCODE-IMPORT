# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::Groups::UnarchiveService, '#execute', feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }

  subject(:service_response) { described_class.new(group, user).execute }

  context 'when the group is already unarchived' do
    let_it_be(:group) { create(:group, owners: [user]) }

    it 'returns an error' do
      expect(service_response).to be_error
      expect(service_response.message).to eq("Group is already unarchived!")
    end
  end

  context 'when ancestor group is archived' do
    let_it_be(:parent) { create(:group, :archived) }
    let_it_be(:group) { create(:group, parent: parent) }
    let_it_be(:user) { create(:user) }

    before_all do
      group.add_owner(user)
    end

    it 'returns an error response' do
      expect(service_response).to be_error
      expect(service_response.message).to eq("Cannot unarchive group since one of the ancestor groups is archived!")
    end
  end

  context 'when the group is archived' do
    let_it_be_with_refind(:group) { create(:group, :archived, owners: [user]) }

    let_it_be_with_reload(:subgroup) { create(:group, parent: group) }
    let_it_be_with_reload(:sub_subgroup) { create(:group, parent: subgroup) }

    let_it_be_with_reload(:project) { create(:project, group: group) }
    let_it_be_with_reload(:subgroup_project) { create(:project, group: subgroup) }

    before do
      # These represents legacy namespaces that were archived independently before we added
      # the restrictions that only the top-level entity will store the `archived` state with
      # its descendant having `ancestor_inherited` status.
      subgroup.namespace_settings.update!(archived: true)
      subgroup.update!(state: :archived)

      sub_subgroup.namespace_settings.update!(archived: true)
      sub_subgroup.update!(state: :archived)

      project.update!(archived: true)
      project.project_namespace.update!(state: :archived)

      subgroup_project.update!(archived: true)
      subgroup_project.project_namespace.update!(state: :archived)
    end

    shared_examples 'rolls back all changes on failure' do
      let(:error_message) { 'random error message' }

      before do
        allow(group).to receive(:unarchive!)

        errors = ActiveModel::Errors.new(group).tap { |e| e.add(:base, error_message) }
        allow(group).to receive(:errors).and_return(errors)
      end

      it 'returns an error response' do
        response = service_response
        expect(response).to be_error
        expect(response.message).to eq("Failed to unarchive group! #{error_message}")
      end

      it 'does not persist any changes' do
        expect { service_response }
          .to not_change { group.namespace_settings.reload.archived }
            .and not_change { subgroup.namespace_settings.reload.archived }
              .and not_change { project.reload.archived }
      end
    end

    context 'when unarchiving succeeds' do
      it 'updates the namespace state' do
        service_response

        expect(group.state).to eq('ancestor_inherited')
      end

      it 'unarchives all descendant groups', :aggregate_failures do
        service_response

        expect(group.namespace_settings.reload.archived).to be(false)
        expect(subgroup.namespace_settings.reload.archived).to be(false)
        expect(sub_subgroup.namespace_settings.reload.archived).to be(false)
      end

      it 'unarchives all projects', :aggregate_failures do
        service_response

        expect(project.reload.archived).to be(false)
        expect(subgroup_project.reload.archived).to be(false)
      end

      it 'returns a success response with the group' do
        expect(service_response).to be_success
      end

      it 'defers the GroupArchivedEvent until the state propagation completes' do
        expect { service_response }.not_to publish_event(Namespaces::Groups::GroupArchivedEvent)
      end

      it 'publishes a GroupArchivedEvent once the state propagation completes' do
        service_response

        expect { Namespaces::StatePropagationWorker.new.perform(group.id) }
          .to publish_event(Namespaces::Groups::GroupArchivedEvent)
          .with(group_id: group.id, root_namespace_id: group.root_ancestor.id)
      end

      context 'when namespace_state_propagation_outbox is disabled' do
        before do
          stub_feature_flags(namespace_state_propagation_outbox: false)
        end

        it 'publishes a GroupArchivedEvent immediately' do
          expect { service_response }.to publish_event(Namespaces::Groups::GroupArchivedEvent)
            .with(group_id: group.id, root_namespace_id: group.root_ancestor.id)
        end
      end

      context 'when the namespace state is already ancestor_inherited' do
        before do
          stub_feature_flags(remove_group_ancestor_inherited_transitions: false)
          group.update_column(:state, Group.states[:ancestor_inherited])
        end

        it 'publishes a GroupArchivedEvent immediately' do
          expect { service_response }.to publish_event(Namespaces::Groups::GroupArchivedEvent)
            .with(group_id: group.id, root_namespace_id: group.root_ancestor.id)
        end
      end
    end

    context 'when unarchiving fails' do
      before do
        allow_next_instance_of(Namespaces::Groups::UnarchiveDescendantsService) do |service|
          allow(service).to receive(:execute).and_raise(ActiveRecord::RecordNotSaved)
        end
      end

      it_behaves_like 'rolls back all changes on failure'
    end

    context 'when unarchiving descendants fails after updating them' do
      before do
        allow_next_instance_of(Namespaces::Groups::UnarchiveDescendantsService) do |service|
          allow(service).to receive(:execute).and_wrap_original do |original|
            original.call
            raise ActiveRecord::RecordNotSaved
          end
        end
      end

      it_behaves_like 'rolls back all changes on failure'
    end
  end
end

# Needs real concurrent connections, so it uses the :delete strategy and no let_it_be.
RSpec.describe Namespaces::Groups::UnarchiveService, 'state propagation lock', :delete, feature_category: :groups_and_projects do
  let!(:user) { create(:user) }
  let!(:group) { create(:group, owners: [user]) }
  let!(:subgroup) { create(:group, :archived, parent: group) }

  before do
    group.namespace_settings.update!(archived: true)
    group.archive!(transition_user: user)
  end

  it_behaves_like 'takes the state propagation lock just before commit' do
    let(:hierarchy_namespace) { group }
    let(:locked_namespace) { subgroup }
    let(:transition) do
      service = described_class.new(group, user)
      -> { service.execute.success? }
    end
  end
end
