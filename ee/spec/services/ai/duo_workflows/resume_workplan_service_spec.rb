# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ResumeWorkplanService, :clean_gitlab_redis_shared_state,
  feature_category: :duo_agent_platform do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:service_account) { create(:user, :service_account) }
  let_it_be(:requester) { create(:user, developer_of: project) }
  let_it_be(:other_developer) { create(:user, developer_of: project) }
  let_it_be(:work_item) { create(:work_item, project: project) }

  let_it_be_with_reload(:workflow) do
    create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
      service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
  end

  let_it_be(:question_note) do
    create(:discussion_note_on_work_item, :resolved, noteable: work_item, project: project, author: requester,
      note: duo_question('Which auth provider should this use?'))
  end

  let_it_be(:reply_note) do
    create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
      note: 'Use Okta')
  end

  let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

  let(:current_user) { requester }
  let(:resumed) { instance_double(::Ai::DuoWorkflows::ExecuteRunService, execute: ServiceResponse.success) }
  let(:workload_pipeline_status) { :success }
  let(:claim) { ::Ai::DuoWorkflows::TurnClaim.new(workflow.id) }
  let(:refused_workflow_id) { workflow.id }

  let(:event_properties) do
    {
      category: ::Gitlab::WorkItems::Instrumentation::TrackingService.name,
      user: current_user,
      project: project,
      namespace: project.project_namespace,
      additional_properties: {
        label: 'answers',
        property: 'Developer',
        source: 'internal',
        work_item_id: work_item.id,
        workflow_id: workflow.id
      }
    }
  end

  subject(:result) { described_class.new(work_item: work_item, current_user: current_user).execute }

  shared_examples 'tracks a refused request' do |reason|
    it "tracks a request failure event labelled #{reason}" do
      expect { result }.to trigger_internal_events('work_item_workplan_request_fail').with(
        category: ::Gitlab::WorkItems::Instrumentation::TrackingService.name,
        user: current_user,
        project: work_item.project,
        namespace: work_item.project&.project_namespace || work_item.namespace,
        additional_properties: {
          label: reason,
          property: 'resume',
          source: 'internal',
          work_item_id: work_item.id,
          workflow_id: refused_workflow_id
        }.compact
      )
    end
  end

  before_all do
    project.add_developer(service_account)
  end

  def duo_question(text)
    "#{text}\n\n```json:duo-question\n#{Gitlab::Json.dump({ type: 'open', question: text })}\n```"
  end

  def expect_resume_with(goal)
    expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new)
      .with(workflow, event: { type: 'input', text: goal }, source_branch: project.default_branch)
      .and_return(resumed)
  end

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_call_original
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    allow(current_user).to receive(:allowed_to_use?).and_return(true)
    allow_next_found_instance_of(User) do |user|
      allow(user).to receive(:allowed_to_use?).and_return(true)
    end
    project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)

    # A CI session is only resumable once the previous workload's pipeline has
    # finished, so give whichever workflow is under test one. Built per example
    # rather than in a `let_it_be`, since several contexts define their own.
    if workload_pipeline_status
      pipeline = create(:ci_pipeline, workload_pipeline_status, project: project)
      workload = create(:ci_workload, pipeline: pipeline, project: project)
      workflow.workflows_workloads.create!(workload: workload, project: project)
    end
  end

  it 'resumes the workflow with the replies as an input event', :aggregate_failures do
    expect_resume_with("Q: Which auth provider should this use? A: Use Okta")

    expect(result).to be_success
    expect(result.payload[:workflow]).to eq(workflow)
  end

  it 'tracks a resume event with answers' do
    allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

    expect { result }.to trigger_internal_events('work_item_workplan_resume').with(event_properties)
  end

  it 'does not track a request failure event' do
    allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

    expect { result }.not_to trigger_internal_events('work_item_workplan_request_fail')
  end

  context 'when the run fails to start' do
    let(:resumed) do
      instance_double(::Ai::DuoWorkflows::ExecuteRunService,
        execute: ServiceResponse.error(message: 'Could not obtain authentication token', reason: :invalid_oauth_token))
    end

    it 'returns the error without tracking a resume event', :aggregate_failures do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect { expect(result).to be_error }.not_to trigger_internal_events('work_item_workplan_resume')
      expect(result.reason).to eq(:invalid_oauth_token)
    end

    it 'releases the turn claim' do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      result

      expect(claim.obtain).to be(true)
    end

    it_behaves_like 'tracks a refused request', 'invalid_oauth_token' do
      before do
        allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)
      end
    end
  end

  context 'when the session ran on CI' do
    it 'resumes it on CI with the replies as the new goal' do
      expect_next_instance_of(::Ai::DuoWorkflows::Runtimes::Ci, workflow,
        params_overrides: { goal: "Q: Which auth provider should this use? A: Use Okta" },
        context: {}, source_branch: project.default_branch) do |runtime|
        expect(runtime).to receive(:execute).and_return(ServiceResponse.success)
      end
      expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

      expect(result).to be_success
    end

    it 'releases the turn claim, since the unfinished pipeline holds back a second resume' do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect(result).to be_success
      expect(claim.obtain).to be(true)
    end
  end

  context 'when the session ran on Workhorse' do
    let(:workload_pipeline_status) { nil }

    it 'resumes it on Workhorse with the replies as the next message' do
      expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
        .with(workflow.id, nil, "Q: Which auth provider should this use? A: Use Okta", {})
      expect(::Ai::DuoWorkflows::Runtimes::Ci).not_to receive(:new)

      expect(result).to be_success
    end

    it 'keeps the turn claim until the turn starts', :aggregate_failures do
      allow(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

      expect(result).to be_success
      expect(claim.obtain).to be(false)

      workflow.resume!

      expect(claim.obtain).to be(true)
    end

    it 'releases the turn claim when the run fails to start', :aggregate_failures do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(
        instance_double(::Ai::DuoWorkflows::ExecuteRunService,
          execute: ServiceResponse.error(message: 'failed', reason: :start_failed))
      )

      expect(result).to be_error
      expect(claim.obtain).to be(true)
    end

    it 'releases the turn claim when the run raises', :aggregate_failures do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_raise(StandardError, 'boom')

      expect { result }.to raise_error(StandardError, 'boom')
      expect(claim.obtain).to be(true)
    end

    context 'when the flag is enabled for the session owner only' do
      let(:current_user) { other_developer }

      before do
        stub_feature_flags(workplan_on_workhorse: requester)
      end

      it 'resumes on Workhorse for a teammate' do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

        expect(result).to be_success
      end
    end

    it 'refuses a second resume before the turn starts', :aggregate_failures do
      expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async).once

      expect(result).to be_success

      second = described_class.new(work_item: work_item, current_user: current_user).execute

      expect(second).to be_error
      expect(second.reason).to eq(:resume_in_progress)
    end

    context 'when the session is not awaiting input' do
      before do
        workflow.update_column(:status, 1)
      end

      it 'returns an error without resuming', :aggregate_failures do
        expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

        expect(result).to be_error
        expect(result.reason).to eq(:not_resumable)
      end
    end
  end

  shared_examples 'refused because flows cannot run' do
    it 'returns an error naming both causes without starting a run', :aggregate_failures do
      expect(::Ai::DuoWorkflows::Runtimes::Ci).not_to receive(:new)
      expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

      expect(result).to be_error
      expect(result.reason).to eq(:feature_unavailable)
      expect(result.message).to eq(described_class::FLOW_EXECUTION_DENIED_ERROR)
      expect(claim.obtain).to be(true)
    end

    it_behaves_like 'tracks a refused request', 'feature_unavailable'
  end

  context 'when the user who started the flow can no longer run flows' do
    let(:current_user) { other_developer }

    before do
      project.member(requester).destroy!
    end

    it_behaves_like 'refused because flows cannot run'
  end

  context "when the flow's service account is not a member of the project" do
    before do
      project.member(service_account).destroy!
    end

    it 'refuses without adding the account back', :aggregate_failures do
      expect(::Ai::ServiceAccountMemberAddService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:service_account_error)
      expect(result.message).to eq(::Ai::DuoWorkflows::ExecuteRunService::SERVICE_ACCOUNT_NOT_MEMBER_ERROR)
      expect(project.member?(service_account)).to be(false)
    end
  end

  context 'when the work item has no workplan workflow' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let(:refused_workflow_id) { nil }

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:not_found)
    end

    it 'does not track a resume event' do
      expect { result }.not_to trigger_internal_events('work_item_workplan_resume')
    end

    it_behaves_like 'tracks a refused request', 'not_found'
  end

  context 'when the user cannot update the work item' do
    let(:current_user) { create(:user) }

    it 'returns a forbidden error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
    end

    it_behaves_like 'tracks a refused request', 'forbidden'
  end

  context 'when the latest workplan workflow is not resumable' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :running, project: project, user: requester, issue_id: work_item.id,
        workflow_definition: 'workplan/v1')
    end

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:not_resumable)
    end

    it_behaves_like 'tracks a refused request', 'not_resumable'
  end

  context 'when the workload pipeline for the previous run has not finished' do
    let(:workload_pipeline_status) { :running }

    it 'refuses rather than starting a second pipeline for the session', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:not_resumable)
    end
  end

  %i[plan_approval_required tool_call_approval_required].each do |status|
    context "when the latest workplan workflow is waiting in #{status}" do
      let_it_be(:work_item) { create(:work_item, project: project) }
      let_it_be(:workflow) do
        create(:duo_workflows_workflow, status, project: project, user: requester, issue_id: work_item.id,
          workflow_definition: 'workplan/v1')
      end

      it 'refuses rather than resuming without a decision', :aggregate_failures do
        expect(workflow.resumable?).to be(true)
        expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

        expect(result).to be_error
        expect(result.reason).to eq(:not_resumable)
      end
    end
  end

  context 'when the project does not allow running Duo flows in CI' do
    before do
      project.project_setting.update!(duo_remote_flows_enabled: false)
    end

    it_behaves_like 'refused because flows cannot run'
  end

  # Managing the work item is the boundary, not having started the flow, so a
  # teammate can carry on a conversation someone else began.
  context 'when the user manages the work item but did not start the flow' do
    let(:current_user) { other_developer }

    it 'resumes' do
      expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect(result).to be_success
    end

    it 'tracks the resume event as the user who resumed' do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect { result }.to trigger_internal_events('work_item_workplan_resume')
        .with(event_properties.merge(user: other_developer))
    end
  end

  context 'when the user did not start the flow and has no GitLab Duo access' do
    let(:current_user) { other_developer }

    before do
      allow(other_developer).to receive(:allowed_to_use?).and_return(false)
    end

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
      expect(result.message).to eq(described_class::EXECUTE_DENIED_ERROR)
    end
  end

  context 'when the minimum role to run flows in the background is above the user' do
    let(:current_user) { other_developer }

    before do
      stub_feature_flags(dap_instance_customizable_permissions: true)
      Ai::Setting.for_organization(project.organization)
        .update!(minimum_access_level_execute_async: ::Gitlab::Access::MAINTAINER)
    end

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
      expect(result.message).to eq(described_class::EXECUTE_DENIED_ERROR)
    end
  end

  context 'when the user is a guest who authored the work item' do
    let_it_be(:guest) { create(:user, guest_of: project) }
    let_it_be(:work_item) { create(:work_item, project: project, author: guest) }
    let_it_be(:guest_workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let(:current_user) { guest }

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:forbidden)
      expect(result.message).to eq(described_class::EXECUTE_DENIED_ERROR)
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(workplan: false)
    end

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:feature_disabled)
    end

    it_behaves_like 'tracks a refused request', 'feature_disabled'
  end

  context 'when the feature flag is enabled for the root group only' do
    before do
      stub_feature_flags(workplan: group)
    end

    it 'resumes' do
      expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect(result).to be_success
    end
  end

  context 'when the feature flag is enabled for the project only' do
    before do
      stub_feature_flags(workplan: project)
    end

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:feature_disabled)
    end
  end

  context 'when the work item does not belong to a project' do
    let_it_be(:work_item) { create(:work_item, :group_level, namespace: group) }
    let(:refused_workflow_id) { nil }

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:project_required)
    end

    it_behaves_like 'tracks a refused request', 'project_required'
  end

  context 'when another resume is already in progress' do
    before do
      claim.obtain
    end

    it 'returns an error without resuming', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:resume_in_progress)
    end

    it_behaves_like 'tracks a refused request', 'resume_in_progress'
  end

  context 'when the workflow stops awaiting input before the claim is obtained' do
    before do
      # Simulates a concurrent resume between the pre-claim check and the claim;
      # status 3 is `:finished` (see the workflow factory trait). The re-check
      # after the claim reads the reloaded record, so it sees the new status.
      allow_next_instance_of(::Ai::DuoWorkflows::TurnClaim) do |turn_claim|
        allow(turn_claim).to receive(:obtain).and_wrap_original do |method|
          workflow.update_column(:status, 3)
          method.call
        end
      end
    end

    it 'returns an error without resuming and releases the claim', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:not_resumable)
      expect(claim.obtain).to be(true)
    end
  end

  context 'when a question was answered but its discussion is still unresolved' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'Use Okta')
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'resumes anyway, since the user asked for it' do
      expect_resume_with("Q: Which auth provider? A: Use Okta")

      expect(result).to be_success
    end
  end

  context 'when no question has been answered' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'resumes with the no-answers message rather than an empty goal' do
      expect_resume_with(described_class::NO_REPLIES_MESSAGE)

      expect(result).to be_success
    end

    it 'tracks a resume event with no answers' do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect { result }.to trigger_internal_events('work_item_workplan_resume')
        .with(event_properties.deep_merge(additional_properties: { label: 'no_answers' }))
    end
  end

  context 'when the flow paused to request more context' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be_with_reload(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient,
        goal: 'Generate a workplan for the work item.')
    end

    let_it_be(:context_request) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: 'The description is too thin to plan from, could you expand it?')
    end

    let_it_be(:context_reply) do
      create(:note, in_reply_to: context_request, noteable: work_item, project: project, author: requester,
        note: 'Done')
    end

    let_it_be(:context_request_link) do
      create(:duo_workflows_workflow_note, workflow: workflow, note: context_request)
    end

    let(:paused_gates) { ['context_gate'] }

    before do
      create(:duo_workflows_checkpoint, workflow: workflow, project: project, checkpoint: {
        channel_values: {
          ui_chat_log: paused_gates.map do |gate|
            { 'message_type' => 'request', 'content' => 'Waiting', 'component_name' => gate }
          end
        }
      })
    end

    it 'resumes with the original goal instead of the replies' do
      expect_resume_with('Generate a workplan for the work item.')

      expect(result).to be_success
    end

    it 'tracks a resume event for the context request' do
      allow(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).and_return(resumed)

      expect { result }.to trigger_internal_events('work_item_workplan_resume')
        .with(event_properties.deep_merge(additional_properties: { label: 'context_request' }))
    end

    context 'when the flow later paused on a question' do
      let(:paused_gates) { %w[context_gate research_gate] }

      it 'does not hand the context request reply back as an answer' do
        expect_resume_with(described_class::NO_REPLIES_MESSAGE)

        expect(result).to be_success
      end

      context 'when the question was answered' do
        let_it_be(:question_note) do
          create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
            note: duo_question('Which auth provider?'))
        end

        let_it_be(:reply_note) do
          create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
            note: 'Use Okta')
        end

        let_it_be(:question_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

        it 'resumes with only the question and its reply' do
          expect_resume_with("Q: Which auth provider? A: Use Okta")

          expect(result).to be_success
        end
      end
    end
  end

  context 'when the question or replies are multi-line markdown' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, :resolved, noteable: work_item, project: project, author: requester,
        note: "Which auth provider?\n\n<!--duo:options [\"Okta\"] duo:recommended 1-->")
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: "Use Okta.\n\n- with SSO enforced")
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'flattens the message to a single line, dropping the payload' do
      expected_goal = 'Q: Which auth provider? A: Use Okta. - with SSO enforced'

      expect_resume_with(expected_goal)

      expect(result).to be_success
    end
  end

  context 'when the question body is only the payload' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      payload = Gitlab::Json.dump({ type: 'open', question: 'Which auth provider?' })

      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: "```json:duo-question\n#{payload}\n```")
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'Use Okta')
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'restates the question from the payload' do
      expect_resume_with('Q: Which auth provider? A: Use Okta')

      expect(result).to be_success
    end
  end

  context 'when the question body is only the legacy marker' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: '<!--duo:options ["Okta", "SAML"]-->')
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'Use Okta')
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'restates the raw marker as the question' do
      expect_resume_with('Q: <!--duo:options ["Okta", "SAML"]--> A: Use Okta')

      expect(result).to be_success
    end
  end

  context 'when the question body is only a payload that is not valid JSON' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: "```json:duo-question\nnot json\n```")
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'Use Okta')
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'restates the raw body as the question' do
      expect_resume_with('Q: ```json:duo-question not json ``` A: Use Okta')

      expect(result).to be_success
    end
  end

  context 'when the question or replies contain shell metacharacters' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, :resolved, noteable: work_item, project: project, author: requester,
        note: duo_question(%q(What's the trigger for a pause (e.g. "On Hold")?)))
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: "It's status-based; see rules & docs.")
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    # The goal travels as a CI variable set with `expand: false` and the sandbox
    # wrapper passes it by reference, so nothing here reaches a shell as code.
    it 'passes them through untouched' do
      expected_goal = "Q: What's the trigger for a pause (e.g. \"On Hold\")? A: It's status-based; see rules & docs."

      expect_resume_with(expected_goal)

      expect(result).to be_success
    end
  end

  context 'when replies come from a Guest, a Planner and a Reporter alongside a Developer reply' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:guest) { create(:user, guest_of: project) }
    let_it_be(:planner) { create(:user, planner_of: project) }
    let_it_be(:reporter) { create(:user, reporter_of: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    let_it_be(:guest_reply) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: guest,
        note: 'Okta, we already pay for it')
    end

    let_it_be(:planner_reply) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: planner,
        note: 'Auth0')
    end

    let_it_be(:reporter_reply) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: reporter,
        note: 'Keycloak')
    end

    let_it_be(:developer_reply) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: other_developer,
        note: 'Use Okta')
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'keeps only the Developer reply' do
      expected_goal = "Q: Which auth provider? A: Use Okta"

      expect_resume_with(expected_goal)

      expect(result).to be_success
    end
  end

  context 'when the only reply comes from a Guest' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:guest) { create(:user, guest_of: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    let_it_be(:guest_reply) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: guest,
        note: 'Okta, we already pay for it')
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'falls back to the no-replies message' do
      expect_resume_with(described_class::NO_REPLIES_MESSAGE)

      expect(result).to be_success
    end
  end

  context 'when the flow posted more than one note' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    let_it_be(:flow_follow_up) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'Still waiting on an answer here')
    end

    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'Use Okta')
    end

    let_it_be(:trigger_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: 'Hey @duo please plan this')
    end

    let_it_be(:trigger_reply) do
      create(:note, in_reply_to: trigger_note, noteable: work_item, project: project, author: requester,
        note: 'Thanks')
    end

    let_it_be(:question_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }
    let_it_be(:follow_up_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: flow_follow_up) }
    let_it_be(:trigger_link) do
      create(:duo_workflows_workflow_note, workflow: workflow, note: trigger_note, link_type: :triggered)
    end

    it 'asks once per discussion and never feeds the flow its own notes back', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new) do |_workflow, event:, **|
        goal = event[:text]

        expect(goal).to eq("Q: Which auth provider? A: Use Okta")
        expect(goal).not_to include('Still waiting on an answer here')
        expect(goal).not_to include('Hey @duo please plan this')

        resumed
      end

      expect(result).to be_success
    end
  end

  # A failed or stopped run leaves its questions open on the work item, and
  # the next run does not ask them again - so their answers have to travel
  # with the resume of whichever run is current.
  context 'when an earlier run was stopped with its question still open' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:stopped_workflow) do
      create(:duo_workflows_workflow, :stopped, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:earlier_question) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    let_it_be(:earlier_reply) do
      create(:note, in_reply_to: earlier_question, noteable: work_item, project: project, author: requester,
        note: 'Use Okta')
    end

    let_it_be(:current_question) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which region?'))
    end

    let_it_be(:earlier_link) do
      create(:duo_workflows_workflow_note, workflow: stopped_workflow, note: earlier_question)
    end

    let_it_be(:current_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: current_question) }

    it 'forwards the answer to the earlier run instead of the no-replies message' do
      expect_resume_with("Q: Which auth provider? A: Use Okta")

      expect(result).to be_success
    end

    it 'keeps the questions in the order asked and never feeds the new run its own follow-up back',
      :aggregate_failures do
      create(:note, in_reply_to: current_question, noteable: work_item, project: project, author: requester,
        note: 'EU')
      follow_up = create(:note, in_reply_to: earlier_question, noteable: work_item, project: project,
        author: requester, note: 'Thanks, noted.')
      create(:duo_workflows_workflow_note, workflow: workflow, note: follow_up)

      expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new) do |_workflow, event:, **|
        goal = event[:text]

        expect(goal).to eq(
          "Q: Which auth provider? A: Use Okta Q: Which region? A: EU"
        )
        expect(goal).not_to include('Thanks, noted.')

        resumed
      end

      expect(result).to be_success
    end
  end

  context 'when the replies are long enough to overflow the goal env var' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:question_note) do
      create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
        note: duo_question('Which auth provider?'))
    end

    # Multibyte, so the byte cap binds before the character cap.
    let_it_be(:reply_note) do
      create(:note, in_reply_to: question_note, noteable: work_item, project: project, author: requester,
        note: 'é' * (::Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH + 1_000))
    end

    let_it_be(:workflow_note_link) { create(:duo_workflows_workflow_note, workflow: workflow, note: question_note) }

    it 'caps the goal by both characters and bytes', :aggregate_failures do
      expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new) do |_workflow, event:, **|
        goal = event[:text]

        expect(goal.length).to be <= ::Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH
        expect(goal.bytesize).to be <= ::Ai::DuoWorkflows::Workflow::GOAL_MAX_BYTESIZE
        expect(goal).to start_with("Q: Which auth provider? A: ")

        resumed
      end

      expect(result).to be_success
    end
  end

  context 'when the answered questions together overflow the goal' do
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:workflow) do
      create(:duo_workflows_workflow, :input_required, project: project, user: requester, issue_id: work_item.id,
        service_account: service_account, workflow_definition: 'workplan/v1', environment: :ambient)
    end

    let_it_be(:questions) do
      %w[One? Two? Three?].map do |question|
        create(:discussion_note_on_work_item, noteable: work_item, project: project, author: requester,
          note: duo_question(question)).tap do |note|
          create(:duo_workflows_workflow_note, workflow: workflow, note: note)
        end
      end
    end

    let(:answers) { { 0 => 'Alpha', 1 => 'Beta', 2 => 'Gamma' } }
    let(:two_pairs_length) { 'Q: Two? A: Beta Q: Three? A: Gamma'.length }

    before do
      answers.each do |index, answer|
        create(:note, in_reply_to: questions[index], noteable: work_item, project: project, author: requester,
          note: answer)
      end
    end

    it 'drops the least recently answered question when over the character limit' do
      stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH', two_pairs_length)

      expect_resume_with('Q: Two? A: Beta Q: Three? A: Gamma')

      expect(result).to be_success
    end

    it 'keeps only the newest pair when two pairs miss the limit by one character' do
      stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH', two_pairs_length - 1)

      expect_resume_with('Q: Three? A: Gamma')

      expect(result).to be_success
    end

    it 'cuts the newest pair when it is over the limit on its own' do
      stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH', 'Q: Three? A:'.length)

      expect_resume_with('Q: Three? A:')

      expect(result).to be_success
    end

    context 'when the newest answers are multibyte' do
      let(:answers) { { 0 => 'Alpha', 1 => 'é' * 20, 2 => 'é' * 20 } }
      let(:two_pairs) { "Q: Two? A: #{'é' * 20} Q: Three? A: #{'é' * 20}" }

      it 'drops the least recently answered question when over the byte limit' do
        stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_BYTESIZE', two_pairs.bytesize)

        expect_resume_with(two_pairs)

        expect(result).to be_success
      end
    end

    context 'when an older thread gets a follow-up reply after the others' do
      it 'ranks the thread by its last reply' do
        create(:note, in_reply_to: questions[0], noteable: work_item, project: project, author: requester,
          note: 'More')
        stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH', 'Q: One? A: Alpha More Q: Three? A: Gamma'.length)

        expect_resume_with('Q: One? A: Alpha More Q: Three? A: Gamma')

        expect(result).to be_success
      end
    end

    context 'when a middle pair is too large' do
      let(:answers) { { 0 => 'Alpha', 1 => 'B' * 200, 2 => 'Gamma' } }

      it 'stops at that pair and does not keep older ones' do
        stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH', 'Q: One? A: Alpha Q: Three? A: Gamma'.length)

        expect_resume_with('Q: Three? A: Gamma')

        expect(result).to be_success
      end
    end

    context 'when the oldest question was answered last' do
      let(:answers) { { 1 => 'Beta', 2 => 'Gamma', 0 => 'Alpha' } }

      it 'keeps its answer and the questions in the order asked' do
        stub_const('Ai::DuoWorkflows::Workflow::GOAL_MAX_LENGTH', 'Q: One? A: Alpha Q: Three? A: Gamma'.length)

        expect_resume_with('Q: One? A: Alpha Q: Three? A: Gamma')

        expect(result).to be_success
      end
    end
  end
end
