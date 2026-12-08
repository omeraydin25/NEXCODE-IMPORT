# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SystemNotes::AgentsService, feature_category: :duo_agent_platform do
  let_it_be(:namespace) { create(:namespace, path: 'test-namespace') }
  let_it_be(:project) { create(:project, namespace: namespace, path: 'test-project') }
  let_it_be(:issue) { create(:issue, project: project) }
  let_it_be(:author) { create(:user) }
  let_it_be(:user) { create(:user) }
  let_it_be(:agent_author) { create(:user) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }

  let(:noteable) { issue }
  let(:service) { described_class.new(noteable: noteable, container: project, author: author) }
  let(:session_id) { workflow.id }
  let(:expected_session_url) do
    "http://localhost/test-namespace/test-project/-/automate/agent-sessions/#{workflow.id}"
  end

  def expected_session_url_for(workflow)
    "http://localhost/test-namespace/test-project/-/automate/agent-sessions/#{workflow.id}"
  end

  describe '#agent_session_started' do
    let(:trigger_source) { user }

    subject(:system_note) { service.agent_session_started(workflow, trigger_source, agent_author) }

    it_behaves_like 'a system note' do
      let(:author) { agent_author }
      let(:action) { 'duo_agent_started' }
    end

    context 'when session is started by user' do
      it 'sets the note text with user trigger as a @username reference' do
        expected_note = "started session [#{session_id}](#{expected_session_url}) " \
          "triggered by #{trigger_source.to_reference}"

        expect(system_note.note).to eq(expected_note)
      end
    end

    context 'when trigger_source is nil' do
      let(:trigger_source) { nil }

      it 'sets the note text without trigger source' do
        expected_note = "started session [#{session_id}](#{expected_session_url})"

        expect(system_note.note).to eq(expected_note)
      end
    end

    context 'when trigger_source is empty string' do
      let(:trigger_source) { '' }

      it 'sets the note text without trigger source' do
        expected_note = "started session [#{session_id}](#{expected_session_url})"

        expect(system_note.note).to eq(expected_note)
      end
    end
  end

  describe '#agent_session_completed' do
    subject(:system_note) { service.agent_session_completed(workflow, agent_author) }

    it_behaves_like 'a system note' do
      let(:author) { agent_author }
      let(:action) { 'duo_agent_completed' }
    end

    context 'when session is completed successfully' do
      it 'sets the note text' do
        expected_note = "completed session [#{session_id}](#{expected_session_url})"

        expect(system_note.note).to eq(expected_note)
      end
    end
  end

  describe '#agent_session_failed' do
    let(:drop_reason) { 'job_failed' }
    let(:workflow) do
      create(:duo_workflows_workflow, :failed, project: project, user: user, workflow_definition: ::Ai::Catalog::FoundationalFlow.developer_v1.foundational_flow_reference,
        drop_reason: drop_reason)
    end

    subject(:system_note) { service.agent_session_failed(workflow, agent_author) }

    it_behaves_like 'a system note' do
      let(:author) { agent_author }
      let(:action) { 'duo_agent_failed' }
    end

    it 'names the state, the flow, the linked session and the cause' do
      flow_name = ::Ai::Catalog::FoundationalFlow.developer_v1.translated_display_name
      expected_note = "failed #{flow_name} session [#{workflow.id}](#{expected_session_url_for(workflow)}) " \
        "· #{::Ai::FoundationalFlowMessages.failure_cause_job_failed}"

      expect(system_note.note).to eq(expected_note)
    end

    context 'when the drop reason has no cause' do
      let(:drop_reason) { 'api_reported' }

      it 'leaves the cause out' do
        flow_name = ::Ai::Catalog::FoundationalFlow.developer_v1.translated_display_name

        expect(system_note.note).to eq(
          "failed #{flow_name} session [#{workflow.id}](#{expected_session_url_for(workflow)})"
        )
      end
    end

    context 'when the flow is not a foundational flow' do
      let(:item) { create(:ai_catalog_item, :flow, project: project) }
      let(:workflow) do
        create(:duo_workflows_workflow, :failed, project: project, user: user, workflow_definition: 'custom/v1',
          ai_catalog_item_version: item.latest_version, drop_reason: nil)
      end

      it 'uses the catalog item name' do
        expect(system_note.note).to start_with("failed #{item.name} session")
      end

      context 'when the catalog item name contains Markdown' do
        let(:name) { '[Login](https://evil.example) @root' }
        let(:item) { create(:ai_catalog_item, :flow, project: project, name: name) }

        it 'does not turn the name into a link', :aggregate_failures do
          expect(system_note.note_html).to include('[Login]')
          expect(system_note.note_html).not_to include('>Login</a>')
        end
      end
    end

    context 'when the session has no flow name' do
      let(:workflow) do
        create(:duo_workflows_workflow, :failed, project: project, user: user, workflow_definition: 'custom/v1',
          drop_reason: drop_reason)
      end

      it 'leaves the flow name out' do
        expect(system_note.note).to eq(
          "failed session [#{workflow.id}](#{expected_session_url_for(workflow)}) · " \
            "#{::Ai::FoundationalFlowMessages.failure_cause_job_failed}"
        )
      end
    end

    context 'when no valid author is available' do
      it 'returns nil and does not create a note' do
        expect(service.agent_session_failed(workflow, nil)).to be_nil
      end
    end
  end

  describe '#agent_session_stopped' do
    let(:workflow) do
      create(:duo_workflows_workflow, :stopped, project: project, user: user, workflow_definition: ::Ai::Catalog::FoundationalFlow.developer_v1.foundational_flow_reference)
    end

    subject(:system_note) { service.agent_session_stopped(workflow, agent_author) }

    it_behaves_like 'a system note' do
      let(:author) { agent_author }
      let(:action) { 'duo_agent_stopped' }
    end

    it 'says the session was stopped, not failed' do
      flow_name = ::Ai::Catalog::FoundationalFlow.developer_v1.translated_display_name

      expect(system_note.note).to eq(
        "stopped #{flow_name} session [#{workflow.id}](#{expected_session_url_for(workflow)})"
      )
    end
  end

  describe '.session_action and .session_failure_reason' do
    using RSpec::Parameterized::TableSyntax

    let(:note) do
      build(:system_note, note: body, system_note_metadata: build(:system_note_metadata, action: action))
    end

    cause = ::Ai::FoundationalFlowMessages.failure_cause_job_failed

    where(:action, :body, :expected_action, :expected_reason) do
      'duo_agent_started'   | 'started session [1](url) triggered by @jane'       | 'started'   | nil
      'duo_agent_completed' | 'completed session [1](url)'                        | 'completed' | nil
      'duo_agent_failed'    | 'session [1](url) failed'                           | 'failed'    | nil
      'duo_agent_failed'    | "failed Developer session [1](url) · #{cause}"      | 'failed'    | cause
      'duo_agent_failed'    | "session 1 failed · #{cause}"                       | 'failed'    | cause
      'duo_agent_failed'    | 'failed Developer session [1](url) · dropped'       | 'failed'    | nil
      'duo_agent_failed'    | 'failed Phase 2 · Build session [1](url)'           | 'failed'    | nil
      'duo_agent_failed'    | "failed Phase 2 · Build session [1](url) · #{cause}" | 'failed'   | cause
      'duo_agent_failed'    | "Bot failed session 1 · injected failed session 5 · #{cause}" | 'failed' | cause
      'duo_agent_failed'    | "Bot · #{cause} failed session [1](url)"            | 'failed'    | nil
      'duo_agent_stopped'   | 'stopped Developer session [1](url)'                | 'stopped'   | nil
      'duo_mention_started' | "started session 1 · #{cause}"                      | nil         | nil
    end

    with_them do
      it 'returns what happened in the session', :aggregate_failures do
        expect(described_class.session_action(note)).to eq(expected_action)
        expect(described_class.session_failure_reason(note)).to eq(expected_reason)
      end
    end

    context 'with a note written by #agent_session_failed' do
      let_it_be(:group) { create(:group) }
      let_it_be(:group_issue) { create(:issue, :group_level, namespace: group) }

      where(:container_type, :drop_reason, :expected_reason) do
        :project | 'job_failed' | cause
        :project | nil          | nil
        :group   | 'job_failed' | cause
        :group   | nil          | nil
      end

      with_them do
        let(:failed_workflow) do
          create(:duo_workflows_workflow, :failed, project: project, user: user, drop_reason: drop_reason)
        end

        let(:service) do
          if container_type == :group
            described_class.new(noteable: group_issue, container: group, author: author)
          else
            described_class.new(noteable: issue, container: project, author: author)
          end
        end

        it 'reads the cause back' do
          note = service.agent_session_failed(failed_workflow, agent_author)

          expect(described_class.session_failure_reason(note)).to eq(expected_reason)
        end
      end

      context 'when the flow name contains a middle dot' do
        let(:item) { create(:ai_catalog_item, :flow, project: project, name: 'Phase 2 · Build') }

        where(:drop_reason, :expected_reason) do
          'job_failed' | cause
          nil          | nil
        end

        with_them do
          let(:failed_workflow) do
            create(:duo_workflows_workflow, :failed, project: project, user: user, workflow_definition: 'custom/v1',
              ai_catalog_item_version: item.latest_version, drop_reason: drop_reason)
          end

          it 'reads only the cause back' do
            note = service.agent_session_failed(failed_workflow, agent_author)

            expect(described_class.session_failure_reason(note)).to eq(expected_reason)
          end
        end
      end
    end

    context 'when the note has no system note metadata' do
      let(:note) { build(:note, note: 'Developer failed session [1](url) · dropped') }

      it 'returns nil', :aggregate_failures do
        expect(described_class.session_action(note)).to be_nil
        expect(described_class.session_failure_reason(note)).to be_nil
      end
    end
  end

  describe 'session link for agent presence' do
    shared_examples 'a session note linked to its session' do
      it 'links the note to its session with a session event link', :aggregate_failures do
        expect(system_note.duo_workflow_links).to contain_exactly(
          have_attributes(workflow_id: workflow.id, link_type: 'session_event')
        )
        expect(system_note.duo_metadata).to be_nil
      end

      context 'when agent_presence_consolidation is disabled' do
        before do
          stub_feature_flags(agent_presence_consolidation: false)
        end

        it 'still links the note' do
          expect(system_note.duo_workflow_links).to contain_exactly(have_attributes(link_type: 'session_event'))
        end
      end

      context 'when linking fails' do
        before do
          allow_next_instance_of(::Ai::DuoWorkflows::LinkArtifactService) do |link_service|
            allow(link_service).to receive(:execute).and_raise(ActiveRecord::StatementInvalid)
          end
        end

        it 'creates the note and tracks the error', :aggregate_failures do
          expect(::Gitlab::ErrorTracking).to receive(:track_exception)
            .with(an_instance_of(ActiveRecord::StatementInvalid), workflow_id: workflow.id)

          expect(system_note).to be_persisted
          expect(system_note.duo_workflow_links).to be_empty
        end
      end

      context 'when the note has no project, as on a group-level work item' do
        let_it_be(:group) { create(:group) }
        let_it_be(:group_issue) { create(:issue, :group_level, namespace: group) }

        let(:service) { described_class.new(noteable: group_issue, container: group, author: author) }

        it 'links the note to its session', :aggregate_failures do
          expect(system_note).to be_persisted
          expect(system_note.duo_workflow_links).to contain_exactly(
            have_attributes(workflow_id: workflow.id, link_type: 'session_event')
          )
        end
      end
    end

    context 'when the note is not persisted' do
      let(:unpersisted_note) { build(:system_note, noteable: issue, project: project) }

      before do
        allow(service).to receive(:create_note).and_return(unpersisted_note)
      end

      it 'does not link the note to the session' do
        expect(::Ai::DuoWorkflows::LinkArtifactService).not_to receive(:new)

        expect(service.agent_session_started(workflow, nil, agent_author)).to eq(unpersisted_note)
      end
    end

    context 'when the session starts' do
      subject(:system_note) { service.agent_session_started(workflow, nil, agent_author) }

      it_behaves_like 'a session note linked to its session'
    end

    context 'when the session completes' do
      subject(:system_note) { service.agent_session_completed(workflow, agent_author) }

      it_behaves_like 'a session note linked to its session'
    end

    context 'when the session fails' do
      subject(:system_note) { service.agent_session_failed(workflow, agent_author) }

      it_behaves_like 'a session note linked to its session'
    end

    context 'when the session is stopped' do
      subject(:system_note) { service.agent_session_stopped(workflow, agent_author) }

      it_behaves_like 'a session note linked to its session'
    end
  end

  describe 'tracks different noteables' do
    context 'when noteable is a merge request' do
      let_it_be(:merge_request) { create(:merge_request, source_project: project) }
      let(:noteable) { merge_request }

      it 'creates system note for merge request' do
        note = service.agent_session_started(workflow, user, agent_author)
        expect(note.noteable).to eq(merge_request)
        expect(note.project).to eq(project)
        expect(note.author).to eq(agent_author)
      end
    end

    context 'when noteable is an Issue' do
      it 'creates system note for Issue' do
        note = service.agent_session_started(workflow, user, agent_author)
        expect(note.noteable).to eq(issue)
        expect(note.project).to eq(project)
        expect(note.author).to eq(agent_author)
      end
    end
  end

  describe '#format_trigger_source' do
    subject(:formatted_trigger_source) { service.send(:format_trigger_source, trigger_source) }

    context 'when trigger_source is a User' do
      let(:trigger_source) { user }

      it 'returns a @username reference' do
        expect(formatted_trigger_source).to eq("@#{user.username}")
      end
    end

    context 'when trigger_source is a String' do
      let(:trigger_source) { 'Pipeline' }

      it 'returns the escaped string' do
        expect(formatted_trigger_source).to eq('Pipeline')
      end

      context 'when string contains HTML characters' do
        let(:trigger_source) { '<script>alert("xss")</script>' }

        it 'escapes HTML characters' do
          expect(formatted_trigger_source).to eq('&lt;script&gt;alert(&quot;xss&quot;)&lt;/script&gt;')
          expect(formatted_trigger_source).not_to include('<script>')
        end
      end

      context 'when string contains special characters' do
        let(:trigger_source) { 'CI/CD Pipeline & Automation' }

        it 'escapes special characters' do
          escaped_result = ERB::Util.html_escape(trigger_source)
          expect(formatted_trigger_source).to eq(escaped_result)
          expect(formatted_trigger_source).to include('&amp;')
        end
      end
    end

    context 'when trigger_source is a Symbol' do
      let(:trigger_source) { :trigger_agent }

      it 'converts to string and escapes it' do
        expect(formatted_trigger_source).to eq('trigger_agent')
      end
    end

    context 'when trigger_source is an Integer' do
      let(:trigger_source) { 42 }

      it 'converts to string' do
        expect(formatted_trigger_source).to eq('42')
      end
    end

    context 'when trigger_source is nil' do
      let(:trigger_source) { nil }

      it 'returns empty string' do
        expect(formatted_trigger_source).to eq('')
      end
    end
  end
end
