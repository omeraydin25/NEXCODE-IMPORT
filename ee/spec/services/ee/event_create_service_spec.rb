# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EventCreateService, feature_category: :service_ping do
  let(:service) { described_class.new }

  describe 'Epics' do
    let(:epic) { create(:epic) }

    describe '#open_epic' do
      it "creates new event" do
        event = service.open_epic(epic, epic.author)

        expect_event(event, 'created')
      end
    end

    describe '#close_epic' do
      it "creates new event" do
        event = service.close_epic(epic, epic.author)

        expect_event(event, 'closed')
      end
    end

    describe '#reopen_epic' do
      it "creates new event" do
        event = service.reopen_epic(epic, epic.author)

        expect_event(event, 'reopened')
      end
    end

    describe '#leave_note' do
      it "creates new event" do
        note = create(:note, noteable: epic)

        event = service.leave_note(note, epic.author)

        expect_event(event, 'commented')
      end
    end

    def expect_event(event, action)
      expect(event).to be_persisted
      expect(event.action).to eq action
      expect(event.project_id).to be_nil
      expect(event.group_id).to eq epic.group_id
    end
  end

  describe 'session output', :request_store do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:human) { create(:user, developer_of: project) }
    let_it_be(:service_account) do
      create(:user, :service_account, composite_identity_enforced: true, developer_of: project)
    end

    let_it_be(:workflow) do
      create(:duo_workflows_workflow, project: project, user: human, service_account: service_account)
    end

    let_it_be(:issue) { create(:issue, project: project, author: human) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project, author: human) }

    def event_author(target, action)
      Event.where(target: target, action: action).last.author
    end

    context 'when the session created a work item' do
      before do
        create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: WorkItem.find(issue.id),
          link_type: :created)
      end

      it 'sets the human who started the session as the event author' do
        service.open_issue(issue, service_account)

        expect(event_author(issue, :created)).to eq(human)
      end

      it 'keeps the service account for later events' do
        service.close_issue(issue, service_account)

        expect(event_author(issue, :closed)).to eq(service_account)
      end

      it 'keeps the service account when agent_presence_consolidation is disabled' do
        stub_feature_flags(agent_presence_consolidation: false)

        service.open_issue(issue, service_account)

        expect(event_author(issue, :created)).to eq(service_account)
      end

      it 'follows the work item author when agent_presence_note_author is disabled' do
        stub_feature_flags(agent_presence_note_author: false)

        service.open_issue(issue, service_account)

        expect(event_author(issue, :created)).to eq(human)
      end

      it 'keeps the service account when the work item is stored under the service account' do
        own_issue = create(:issue, project: project, author: service_account)
        create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: WorkItem.find(own_issue.id),
          link_type: :created)

        service.open_issue(own_issue, service_account)

        expect(event_author(own_issue, :created)).to eq(service_account)
      end

      it 'keeps another service account' do
        other = create(:user, :service_account, developer_of: project)

        service.open_issue(issue, other)

        expect(event_author(issue, :created)).to eq(other)
      end

      it 'keeps a human actor' do
        other = create(:user, developer_of: project)

        service.close_issue(issue, other)

        expect(event_author(issue, :closed)).to eq(other)
      end
    end

    context 'when the session did not create the work item' do
      it 'keeps the service account' do
        service.open_issue(issue, service_account)

        expect(event_author(issue, :created)).to eq(service_account)
      end
    end

    context 'when the session created a merge request' do
      before do
        create(:duo_workflows_workflow_merge_request, workflow: workflow, merge_request: merge_request,
          link_type: :created)
      end

      it 'sets the human who started the session as the event author' do
        service.open_mr(merge_request, service_account)

        expect(event_author(merge_request, :created)).to eq(human)
      end

      it 'keeps the service account for later events' do
        service.close_mr(merge_request, service_account)

        expect(event_author(merge_request, :closed)).to eq(service_account)
      end
    end

    context 'when the session posted a note' do
      let_it_be(:note) { create(:note, noteable: issue, project: project, author: human) }

      before do
        create(:duo_workflows_workflow_note, workflow: workflow, note: note, link_type: :created)
      end

      it 'sets the human who started the session as the event author' do
        service.leave_note(note, service_account)

        expect(event_author(note, :commented)).to eq(human)
      end

      it 'sets the human when the composite identity resolves the note author to the service account' do
        ::Gitlab::Auth::Identity.new(service_account).link!(human)

        service.leave_note(note, human)

        expect(event_author(note, :commented)).to eq(human)
      end

      it 'keeps the service account when the note is stored under the service account' do
        own_note = create(:note, noteable: issue, project: project, author: service_account)
        create(:duo_workflows_workflow_note, workflow: workflow, note: own_note, link_type: :created)

        service.leave_note(own_note, service_account)

        expect(event_author(own_note, :commented)).to eq(service_account)
      end
    end

    describe 'linking the event to the session' do
      let_it_be(:milestone) { create(:milestone, project: project) }

      def event_for(target, action)
        Event.where(target: target, action: action).last
      end

      context 'when the session makes the request' do
        around do |example|
          ::Gitlab::ApplicationContext.with_context(duo_workflow_id: workflow.id.to_s) { example.run }
        end

        before do
          allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
          stub_ee_application_setting(duo_features_enabled: true)
          allow(human).to receive(:allowed_to_use?).with(:duo_agent_platform, anything).and_return(true)
        end

        context 'when the request carries the composite identity of the session service account' do
          before do
            ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, human, context: :authentication)
          end

          it 'links the event', :aggregate_failures do
            service.close_issue(issue, human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: workflow, author: human)
          end

          it 'links an event for any kind of record' do
            service.close_milestone(milestone, human)

            expect(event_for(milestone, :closed).agent_session).to eq(workflow)
          end

          it 'copies the sharding key from the session' do
            service.close_issue(issue, human)

            expect(event_for(issue, :closed).duo_created_workflow_link)
              .to have_attributes(project_id: project.id, namespace_id: nil)
          end

          it 'links the event and keeps the service account when agent_presence_note_author is disabled',
            :aggregate_failures do
            stub_feature_flags(agent_presence_note_author: false)

            service.close_issue(issue, human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: workflow, author: service_account)
          end

          it 'links the event and keeps the service account when agent_presence_consolidation is disabled',
            :aggregate_failures do
            stub_feature_flags(agent_presence_consolidation: false)

            service.close_issue(issue, human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: workflow, author: service_account)
          end

          it 'creates the event when linking fails', :aggregate_failures do
            allow(::Ai::DuoWorkflows::LinkArtifactService).to receive(:new).and_raise(StandardError)
            expect(::Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(StandardError), workflow_id: workflow.id)

            service.close_issue(issue, human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: nil, author: human)
          end

          it 'creates the event when resolving the session fails', :aggregate_failures do
            allow(::Ai::FlowTriggers::CallerContext)
              .to receive(:authorized_parent_workflow_for_request).and_raise(StandardError)
            expect(::Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(StandardError), workflow_id: workflow.id.to_s)

            service.close_issue(issue, human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: nil, author: service_account)
          end

          context 'when the user cannot update the session' do
            let(:workflow) do
              create(:duo_workflows_workflow, project: project, user: create(:user), service_account: service_account)
            end

            it 'does not link the event' do
              service.close_issue(issue, human)

              expect(event_for(issue, :closed).agent_session).to be_nil
            end
          end
        end

        context 'when a service account acting for another human sends the session id' do
          let_it_be(:other_human) { create(:user, developer_of: project) }

          before do
            allow(other_human).to receive(:allowed_to_use?).with(:duo_agent_platform, anything).and_return(true)
            ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, other_human, context: :authentication)
          end

          it 'does not link the event', :aggregate_failures do
            service.close_issue(issue, other_human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: nil, author: service_account)
          end
        end

        context 'when the session has no service account' do
          let(:workflow) { create(:duo_workflows_workflow, project: project, user: human) }

          it 'links the event of the human who started it', :aggregate_failures do
            service.close_issue(issue, human)

            expect(event_for(issue, :closed)).to have_attributes(agent_session: workflow, author: human)
          end
        end

        context 'when the request carries no composite identity' do
          it 'does not link the event' do
            service.close_issue(issue, human)

            expect(event_for(issue, :closed).agent_session).to be_nil
          end
        end
      end

      context 'when the event is created outside the request' do
        before do
          create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: WorkItem.find(issue.id),
            link_type: :created)
        end

        it 'links the created event of a record the session created' do
          service.open_issue(issue, service_account)

          expect(event_for(issue, :created).agent_session).to eq(workflow)
        end

        it 'links the event when the record is stored under the human' do
          note = create(:note, noteable: issue, project: project, author: human)
          create(:duo_workflows_workflow_note, workflow: workflow, note: note, link_type: :created)

          service.leave_note(note, human)

          expect(event_for(note, :commented).agent_session).to eq(workflow)
        end

        it 'links the event when agent_presence_consolidation is disabled' do
          stub_feature_flags(agent_presence_consolidation: false)

          service.open_issue(issue, service_account)

          expect(event_for(issue, :created).agent_session).to eq(workflow)
        end

        it 'does not link later events' do
          service.close_issue(issue, service_account)

          expect(event_for(issue, :closed).agent_session).to be_nil
        end

        it 'does not link the event of a record the session did not create' do
          service.open_mr(merge_request, service_account)

          expect(event_for(merge_request, :created).agent_session).to be_nil
        end
      end
    end

    context 'when the session has no human' do
      let_it_be(:workflow) do
        create(:duo_workflows_workflow, project: project, user: service_account, service_account: service_account)
      end

      before do
        create(:duo_workflows_workflow_work_item, workflow: workflow, work_item: WorkItem.find(issue.id),
          link_type: :created)
      end

      it 'keeps the service account' do
        service.open_issue(issue, service_account)

        expect(event_author(issue, :created)).to eq(service_account)
      end
    end
  end
end
