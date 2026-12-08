# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Issues::ReopenService, feature_category: :team_planning do
  describe '#execute' do
    before do
      stub_licensed_features(epics: true)
    end

    context 'when project bot it logs audit events' do
      let(:service) { described_class.new(container: project, current_user: project_bot) }
      let_it_be(:project_bot) { create(:user, :project_bot, email: "bot@example.com") }
      let_it_be(:project) { create(:project, :small_repo, maintainers: project_bot) }

      include_examples 'audit event logging' do
        let(:issue) { create(:issue, :closed, title: "My issue", project: project, author: project_bot) }
        let(:operation) { service.execute(issue) }
        let(:event_type) { 'issue_reopened_by_project_bot' }
        def fail_condition!
          expect(project_bot).to receive(:project_bot?).and_return(false)
        end
        let(:attributes) do
          {
            author_id: project_bot.id,
            entity_id: issue.project.id,
            entity_type: 'Project',
            details: {
              author_name: project_bot.name,
              event_name: 'issue_reopened_by_project_bot',
              target_id: issue.id,
              target_type: 'Issue',
              target_details: {
                iid: issue.iid,
                id: issue.id
              }.to_s,
              author_class: project_bot.class.name,
              custom_message: "Reopened Issue #{issue.title}"
            }
          }
        end
      end
    end

    context 'when project bot reopens a ticket it logs audit events' do
      let(:service) { described_class.new(container: project, current_user: project_bot) }
      let_it_be(:project_bot) { create(:user, :project_bot, email: "bot@example.com") }
      let_it_be(:project) { create(:project, :small_repo, maintainers: project_bot) }

      include_examples 'audit event logging' do
        let(:ticket) { create(:issue, :ticket, :closed, title: "My ticket", project: project, author: project_bot) }
        let(:operation) { service.execute(ticket) }
        let(:event_type) { 'ticket_reopened_by_project_bot' }
        def fail_condition!
          expect(project_bot).to receive(:project_bot?).and_return(false)
        end
        let(:attributes) do
          {
            author_id: project_bot.id,
            entity_id: ticket.project.id,
            entity_type: 'Project',
            details: {
              author_name: project_bot.name,
              event_name: 'ticket_reopened_by_project_bot',
              target_id: ticket.id,
              target_type: 'Issue',
              target_details: {
                iid: ticket.iid,
                id: ticket.id
              }.to_s,
              author_class: project_bot.class.name,
              custom_message: "Reopened Ticket #{ticket.title}"
            }
          }
        end
      end
    end

    context 'when project bot reopens a work item with a converted custom type it logs audit events' do
      let_it_be(:group) { create(:group) }
      let_it_be(:project_bot) { create(:user, :project_bot, email: "bot@example.com", maintainer_of: group) }
      let_it_be(:project) { create(:project, :small_repo, group: group, maintainers: project_bot) }
      let_it_be(:story_type) do
        create(:work_item_custom_type, :converted_from_task, namespace: group, name: 'Story')
      end

      let(:service) { described_class.new(container: project, current_user: project_bot) }

      before do
        stub_saas_features(namespace_scoped_work_item_types: true)
      end

      include_examples 'audit event logging' do
        let(:story) do
          create(:work_item, :closed, title: "My story", project: project, author: project_bot,
            work_item_type: story_type)
        end

        let(:operation) { service.execute(story) }
        let(:event_type) { 'task_reopened_by_project_bot' }
        def fail_condition!
          expect(project_bot).to receive(:project_bot?).and_return(false)
        end
        let(:attributes) do
          {
            author_id: project_bot.id,
            entity_id: story.project.id,
            entity_type: 'Project',
            details: {
              author_name: project_bot.name,
              event_name: 'task_reopened_by_project_bot',
              target_id: story.id,
              target_type: 'WorkItem',
              target_details: {
                iid: story.iid,
                id: story.id
              }.to_s,
              author_class: project_bot.class.name,
              custom_message: "Reopened Story #{story.title}"
            }
          }
        end
      end
    end

    context 'when project bot reopens a group-level epic it logs audit events' do
      let(:service) { described_class.new(container: group, current_user: project_bot) }
      let_it_be(:project_bot) { create(:user, :project_bot, email: "bot@example.com") }
      let_it_be(:group) { create(:group, maintainers: project_bot) }

      include_examples 'audit event logging' do
        let(:licensed_features_to_stub) { { epics: true } }
        let(:work_item) { create(:work_item, :epic, :closed, title: "My epic", namespace: group, author: project_bot) }
        let(:operation) { service.execute(work_item) }
        let(:event_type) { 'epic_reopened_by_project_bot' }
        def fail_condition!
          expect(project_bot).to receive(:project_bot?).and_return(false)
        end
        let(:attributes) do
          {
            author_id: project_bot.id,
            entity_id: group.id,
            entity_type: 'Group',
            details: {
              author_name: project_bot.name,
              event_name: 'epic_reopened_by_project_bot',
              target_id: work_item.id,
              target_type: 'WorkItem',
              target_details: {
                iid: work_item.iid,
                id: work_item.id
              }.to_s,
              author_class: project_bot.class.name,
              custom_message: "Reopened Epic #{work_item.title}"
            }
          }
        end
      end
    end

    context 'when is epic work item' do
      let_it_be(:current_user) { create(:user) }
      let_it_be(:group) { create(:group) }

      let_it_be_with_reload(:work_item) { create(:work_item, :closed, :epic_with_legacy_epic, namespace: group) }
      let_it_be_with_reload(:epic) { work_item.synced_epic }
      let(:service) { described_class.new(container: group, current_user: current_user) }

      subject(:execute) { service.execute(work_item) }

      before_all do
        group.add_maintainer(current_user)
      end

      it_behaves_like 'syncs all data from an epic to a work item'

      it 'syncs the state to the epic' do
        expect { execute }.to change { epic.reload.state }.from('closed').to('opened')
          .and change { work_item.reload.state }.from('closed').to('opened')

        expect(work_item.closed_by).to be_nil
        expect(work_item.closed_at).to be_nil
      end

      it 'publishes a work item reopened event' do
        expect { execute }
          .to publish_event(::WorkItems::WorkItemReopenedEvent)
          .with({
            id: work_item.id,
            namespace_id: work_item.namespace.id
          })
      end

      context 'when epic and work item was already opened' do
        before do
          epic.reopen!
          work_item.reopen!
        end

        it 'does not change the state' do
          expect { execute }.to not_change { epic.reload.state }
            .and not_change { work_item.reload.state }
        end
      end

      context 'when the epic is already open' do
        before do
          epic.reopen!
        end

        it 'does not error and changes both to open' do
          expect { execute }.not_to raise_error

          expect(work_item.reload.state).to eq('opened')
          expect(epic.reload.state).to eq('opened')
        end
      end

      context 'when reopening the epic fails due to an error' do
        before do
          allow_next_found_instance_of(Epic) do |epic|
            allow(epic).to receive(:reopen!).and_raise(ActiveRecord::RecordInvalid.new)
          end
        end

        it 'rolls back updating the work_item, logs error and raises it' do
          expect(Gitlab::EpicWorkItemSync::Logger).to receive(:error)
            .with({
              message: "Not able to sync reopening epic work item",
              error_message: 'Record invalid',
              work_item_id: work_item.id
            })

          expect(Gitlab::ErrorTracking)
            .to receive(:track_and_raise_exception)
                  .with(an_instance_of(ActiveRecord::RecordInvalid), { work_item_id: work_item.id })
                  .and_call_original

          expect { execute }.to raise_error(ActiveRecord::RecordInvalid)

          expect(work_item.reload.state).to eq('closed')
          expect(epic.reload.state).to eq('closed')
        end
      end

      context 'when it has no legacy epic' do
        let_it_be_with_reload(:work_item) { create(:work_item, :closed, :epic, namespace: group) }

        it 'reopens the work item' do
          execute

          expect(work_item.reload.state).to eq('opened')
        end
      end
    end

    context 'when reopening regular work items' do
      let_it_be(:current_user) { create(:user) }
      let_it_be(:group) { create(:group) }
      let_it_be_with_reload(:task_work_item) { create(:work_item, :task, :closed, namespace: group) }

      let(:service) { described_class.new(container: group, current_user: current_user) }

      subject(:execute) { service.execute(task_work_item) }

      before_all do
        group.add_developer(current_user)
      end

      it 'publishes a work item reopened event for tasks' do
        expect { execute }
          .to publish_event(::WorkItems::WorkItemReopenedEvent)
          .with({
            id: task_work_item.id,
            namespace_id: task_work_item.namespace.id
          })
      end

      it 'reopens the task work item' do
        expect { execute }.to change { task_work_item.reload.state }.from('closed').to('opened')
      end

      context 'with weight rollup scenarios' do
        let_it_be(:project) { create(:project, developers: current_user) }
        let_it_be(:parent_issue) { create(:work_item, :issue, project: project) }
        let_it_be_with_reload(:child_task_1) { create(:work_item, :task, project: project, weight: 3) }
        let_it_be(:child_task_2) { create(:work_item, :task, project: project, weight: 2) }

        let_it_be(:parent_link_1) { create(:parent_link, work_item: child_task_1, work_item_parent: parent_issue) }
        let_it_be(:parent_link_2) { create(:parent_link, work_item: child_task_2, work_item_parent: parent_issue) }

        before do
          # Close the child task so it can be reopened in the test
          child_task_1.close!
          # Initialize parent weights with all children closed
          WorkItems::Weights::UpdateWeightsService.new([parent_issue]).execute
        end

        it 'triggers weight update when child is reopened', :sidekiq_inline do
          expect(WorkItems::Weights::UpdateWeightsWorker)
            .to receive(:perform_async)
            .with(array_including(child_task_1.id))

          described_class.new(container: project, current_user: current_user).execute(child_task_1)
        end
      end
    end

    context "when current_status" do
      let_it_be(:current_user) { create(:user) }
      let_it_be(:group) { create(:group) }
      let_it_be(:project) { create(:project, group: group) }
      let_it_be_with_reload(:work_item) { create(:work_item, :task, :closed, project: project) }

      let(:status_update_service) { instance_double(::WorkItems::Widgets::Statuses::UpdateService) }
      let(:opened_status) { build(:work_item_system_defined_status, :to_do) }
      let(:in_progress_status) { build(:work_item_system_defined_status, :in_progress) }

      subject(:execute) do
        described_class.new(container: group, current_user: current_user).execute(work_item, status: status)
      end

      before_all do
        group.add_maintainer(current_user)
      end

      before do
        stub_licensed_features(work_item_status: true)
      end

      context "when argument status is nil" do
        let(:status) { nil }

        it 'does not call the status update service' do
          expect(::WorkItems::Widgets::Statuses::UpdateService).not_to receive(:new)

          execute
        end

        context 'when issue has an existing current status record' do
          before do
            create(
              :work_item_current_status,
              work_item_id: work_item.id,
              system_defined_status_id: build(:work_item_system_defined_status, :done).id
            )
          end

          it "calls the status update service with the default status" do
            expect(::WorkItems::Widgets::Statuses::UpdateService).to receive(:new)
              .with(work_item, current_user, :default)
              .and_return(status_update_service)
            expect(status_update_service).to receive(:execute)

            execute
          end
        end

        context 'when namespace has a custom lifecycle' do
          let!(:custom_lifecycle) do
            create(:work_item_custom_lifecycle, namespace: group).tap do |lifecycle|
              create(:work_item_type_custom_lifecycle, lifecycle: lifecycle, work_item_type: work_item.work_item_type)
            end
          end

          it "calls the status update service with the default status" do
            expect(::WorkItems::Widgets::Statuses::UpdateService).to receive(:new)
              .with(work_item, current_user, :default)
              .and_return(status_update_service)
            expect(status_update_service).to receive(:execute)

            execute
          end

          context 'when feature becomes unlicensed' do
            before do
              custom_lifecycle

              stub_licensed_features(work_item_status: false)
            end

            it "calls the status update service with the default status" do
              expect(::WorkItems::Widgets::Statuses::UpdateService).to receive(:new)
                .with(work_item, current_user, :default)
                .and_return(status_update_service)
              expect(status_update_service).to receive(:execute)

              execute
            end
          end
        end
      end

      context "when argument status is not nil" do
        let(:status) { in_progress_status }

        it "calls the status update service with the given status" do
          expect(::WorkItems::Widgets::Statuses::UpdateService).to receive(:new)
            .with(work_item, current_user, in_progress_status)
            .and_return(status_update_service)
          expect(status_update_service).to receive(:execute)

          execute
        end
      end

      context 'when an issue is reopened' do
        let_it_be_with_reload(:issue) { create(:issue, :closed, project: project) }

        subject(:execute) do
          described_class.new(container: project, current_user: current_user).execute(issue)
        end

        before do
          create(
            :work_item_current_status,
            work_item_id: issue.id,
            system_defined_status_id: build(:work_item_system_defined_status, :done).id
          )
          issue.association(:current_status).reset
        end

        it 'includes the status transition in the webhook changes payload' do
          old_status = issue.status_with_fallback

          execute

          hook_data = issue.to_hook_data(current_user,
            old_associations: { status: old_status },
            action: 'update')

          status_change = hook_data[:changes][:status]
          expect(status_change[:previous]).to include('name' => 'Done', 'category' => :done)
          expect(status_change[:current]).to include('name' => 'To do', 'category' => :to_do)
        end
      end

      context 'when reopened directly through the reopen service (reopen quick action path)' do
        let_it_be_with_reload(:work_item) { create(:work_item, :issue, :closed, project: project) }

        def reopen_hook_status_change(work_item)
          hook_changes = []

          allow_next_found_instance_of(Project) do |found_project|
            allow(found_project).to receive(:execute_hooks) do |data, scope|
              hook_changes << data.dig(:changes, :status) if scope == :issue_hooks
            end
          end

          described_class.new(container: project, current_user: current_user).execute(Issue.find(work_item.id))

          hook_changes.sole
        end

        context 'with a current status record' do
          before do
            create(
              :work_item_current_status,
              work_item_id: work_item.id,
              system_defined_status_id: build(:work_item_system_defined_status, :done).id
            )
            work_item.association(:current_status).reset
          end

          it 'reports the status transition in the reopen webhook' do
            expect(reopen_hook_status_change(work_item)).to match(
              previous: include('name' => 'Done', 'category' => :done),
              current: include('name' => 'To do', 'category' => :to_do)
            )
          end

          it 'reports the transition only on the update hook when the status is set via the status widget' do
            status_by_action = {}

            allow_next_found_instance_of(Project) do |found_project|
              allow(found_project).to receive(:execute_hooks) do |data, scope|
                next unless scope == :issue_hooks

                status_by_action[data[:object_attributes][:action]] = data.dig(:changes, :status)
              end
            end

            ::WorkItems::UpdateService.new(
              container: project,
              current_user: current_user,
              widget_params: { status_widget: { status: build(:work_item_system_defined_status, :to_do) } }
            ).execute(work_item)

            expect(status_by_action['reopen']).to be_nil
            expect(status_by_action['update']).to match(
              previous: include('name' => 'Done', 'category' => :done),
              current: include('name' => 'To do', 'category' => :to_do)
            )
          end

          context 'when the work_item_status feature is unlicensed' do
            before do
              stub_licensed_features(work_item_status: false)
            end

            it 'does not capture a status' do
              service = described_class.new(container: project, current_user: current_user)
              old_associations = nil

              allow(service).to receive(:execute_hooks) do |_hook_issue, action, **kwargs|
                old_associations = kwargs[:old_associations] if action == 'reopen'
              end

              service.execute(work_item)

              expect(old_associations).to eq({})
            end
          end
        end

        context 'without a current status record' do
          it 'does not report a status change' do
            expect(reopen_hook_status_change(work_item)).to be_nil
          end

          it 'does not create a current status record' do
            expect do
              described_class.new(container: project, current_user: current_user).execute(work_item)
            end.not_to change { ::WorkItems::Statuses::CurrentStatus.count }
          end
        end
      end
    end
  end
end
