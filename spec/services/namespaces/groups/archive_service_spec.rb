# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::Groups::ArchiveService, '#execute', feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be_with_refind(:group) { create(:group) }

  before_all do
    group.add_owner(user)
  end

  subject(:service_response) { described_class.new(group, user).execute }

  context 'when the user does not have permission to archive the group' do
    let(:user) { nil }

    it 'returns an error response' do
      expect(service_response).to be_error
      expect(service_response.message).to eq("You don't have permissions to archive this group!")
    end
  end

  context 'when the group is already archived' do
    before do
      group.namespace_settings.update!(archived: true)
    end

    it 'returns an error response' do
      expect(service_response).to be_error
      expect(service_response.message).to eq("Group is already archived!")
    end
  end

  context 'when ancestor group is already archived' do
    let_it_be_with_reload(:parent) { create(:group) }
    let_it_be(:group) { create(:group, parent: parent) }
    let_it_be(:user) { create(:user) }

    before_all do
      group.add_owner(user)
      parent.update!(archived: true)
    end

    it 'returns an error response' do
      expect(service_response).to be_error
      expect(service_response.message)
        .to eq("Cannot archive group since one of the ancestor groups is already archived!")
    end
  end

  context 'when the group is not archived' do
    let_it_be_with_reload(:subgroup) { create(:group, archived: true, parent: group) }
    let_it_be_with_reload(:sub_subgroup) { create(:group, archived: true, parent: subgroup) }

    let_it_be_with_reload(:archived_project) { create(:project, archived: true, group: group) }
    let_it_be_with_reload(:archived_subgroup_project) { create(:project, archived: true, group: subgroup) }

    before do
      group.namespace_settings.update!(archived: false)
    end

    shared_examples 'rolls back all changes on failure' do
      let(:error_message) { 'random error message' }

      before do
        allow(group).to receive(:archive!)

        errors = ActiveModel::Errors.new(group).tap { |e| e.add(:base, error_message) }
        allow(group).to receive(:errors).and_return(errors)
      end

      it 'returns an error response' do
        response = service_response

        expect(response).to be_error
        expect(response.message).to eq("Failed to archive group! #{error_message}")
      end

      it 'does not persist any changes' do
        expect { service_response }
          .to not_change { group.namespace_settings.reload.archived }
            .and not_change { subgroup.namespace_settings.reload.archived }
              .and not_change { archived_project.reload.archived }
      end
    end

    context 'when group state is archived but archived attribute is false' do
      before do
        group.update!(state: :archived)
      end

      it 'allows archiving and skips state transition' do
        result = service_response

        expect(result).to be_success
        expect(group.reload.namespace_settings.archived).to be(true)
        expect(group.state).to eq('archived')
      end
    end

    context 'when subgroup was archived before parent group was archived' do
      let(:subgroup) { create(:group, parent: group) }

      it 'allows re-archiving subgroup after parent group archive and unarchive cycle' do
        result = described_class.new(subgroup, user).execute
        expect(result).to be_success
        expect(subgroup.reload.namespace_settings.archived).to be(true)

        result = described_class.new(group.reload, user).execute
        expect(result).to be_success

        result = Namespaces::Groups::UnarchiveService.new(group.reload, user).execute
        expect(result).to be_success

        result = described_class.new(subgroup.reload, user).execute
        expect(result).to be_success
        expect(subgroup.reload.namespace_settings.archived).to be(true)
        expect(subgroup.state).to eq('archived')
      end
    end

    context 'when archiving succeeds' do
      it 'archives the group' do
        service_response

        expect(group.namespace_settings.reload.archived).to be(true)
      end

      it 'updates the namespace state' do
        service_response

        expect(group.state).to eq('archived')
      end

      it 'unarchives all descendant groups', :aggregate_failures do
        service_response

        expect(subgroup.namespace_settings.reload.archived).to be(false)
        expect(sub_subgroup.namespace_settings.reload.archived).to be(false)
      end

      it 'unarchives all projects', :aggregate_failures do
        service_response

        expect(archived_project.reload.archived).to be(false)
        expect(archived_subgroup_project.reload.archived).to be(false)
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

      context 'when the namespace state is already archived' do
        before do
          group.update_column(:state, Group.states[:archived])
        end

        it 'publishes a GroupArchivedEvent immediately' do
          expect { service_response }.to publish_event(Namespaces::Groups::GroupArchivedEvent)
            .with(group_id: group.id, root_namespace_id: group.root_ancestor.id)
        end
      end

      it 'enqueues UnlinkProjectForksWorker' do
        expect(Namespaces::UnlinkProjectForksWorker)
          .to receive(:perform_async).with(group.id, user.id)

        service_response
      end
    end

    context 'when archiving fails' do
      before do
        allow(group.namespace_settings).to receive(:update!).and_raise(ActiveRecord::RecordInvalid)
      end

      it_behaves_like 'rolls back all changes on failure'
    end

    context 'when unarchiving descendants fails' do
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

  context 'when the group is scheduled for deletion' do
    before do
      group.schedule_deletion!(transition_user: user)
      create(:group_deletion_schedule, group: group)
    end

    it 'returns an error response' do
      response = service_response

      expect(response).to be_error
      expect(response.message).to eq("Cannot archive group since it is scheduled for deletion.")
    end

    context 'when archiving subgroup' do
      let_it_be(:subgroup) { create(:group, parent: group) }

      it 'returns an error response' do
        response = described_class.new(subgroup, user).execute

        expect(response).to be_error
        expect(response.message).to eq("Cannot archive group since it is scheduled for deletion.")
      end
    end
  end

  context 'when the group deletion is in progress' do
    before do
      group.start_deletion!(transition_user: user)
    end

    it 'returns an error response without archiving the group' do
      response = service_response

      expect(response).to be_error
      expect(response.message).to eq("Cannot archive group since its deletion is in progress.")
      expect(group.reload).not_to be_self_archived
    end

    context 'when the group is also scheduled for deletion' do
      before do
        stub_feature_flags(replace_group_deletion_schedule: false)
        create(:group_deletion_schedule, group: group)
      end

      it 'returns the deletion in progress error' do
        response = service_response

        expect(response).to be_error
        expect(response.message).to eq("Cannot archive group since its deletion is in progress.")
      end
    end
  end

  describe "#error_response" do
    subject(:error_response_result) { described_class.new(group, user).send(:error_response, "Test error message") }

    it "returns a service response error" do
      expect(error_response_result).to be_error
      expect(error_response_result.message).to eq("Test error message")
    end
  end
end

# Needs real concurrent connections, so it uses the :delete strategy and no let_it_be.
RSpec.describe Namespaces::Groups::ArchiveService, 'concurrent subgroup transition', :delete, feature_category: :groups_and_projects do
  include Database::BlockedSessionHelpers

  let!(:user) { create(:user) }
  let!(:group) { create(:group, owners: [user]) }
  let!(:subgroup) { create(:group, :archived, parent: group) }

  it_behaves_like 'takes the state propagation lock just before commit' do
    let(:hierarchy_namespace) { group }
    let(:locked_namespace) { subgroup }
    let(:transition) do
      service = described_class.new(group, user)
      -> { service.execute.success? }
    end
  end

  context 'when a subgroup transition starts after the group has locked its descendants' do
    it 'does not deadlock' do
      paused = Queue.new
      release = Queue.new
      service = described_class.new(group, user)
      concurrent_subgroup = Group.find(subgroup.id)

      allow_next_instance_of(Namespaces::Groups::UnarchiveDescendantsService, group) do |descendants_service|
        allow(descendants_service).to receive(:unarchive_all_projects).and_wrap_original do |original|
          paused << backend_pid
          release.pop(timeout: 10)
          original.call
        end
      end

      archiver = Thread.new { service.execute }
      archiver_pid = paused.pop(timeout: 10)
      raise 'the archive did not start' unless archiver_pid

      unarchiver = Thread.new { concurrent_subgroup.unarchive(transition_user: user) }
      wait_until_a_session_is_blocked_by(archiver_pid)
      release << true

      expect(archiver.value).to be_success
      expect(unarchiver.value).to be(true)
      expect(group.reload.state_name).to eq(:archived)
      expect(subgroup.reload.state_name).to eq(:ancestor_inherited)
    ensure
      release << true
      [archiver, unarchiver].compact.each { |thread| thread.join(10) }
    end
  end
end
