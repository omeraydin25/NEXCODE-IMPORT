# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CheckInFlightSessionService, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:other_merge_request) do
    create(:merge_request, source_project: project, target_project: project, source_branch: 'other')
  end

  let(:workflow_definition) { 'code_review/v1' }
  let(:revision_resolver) { ->(resource:) { "rev-#{resource.id}-new" } }
  let(:concurrency) { { live_statuses: %i[created running] } }
  let(:flow) do
    ::Ai::Catalog::FoundationalFlow.new(foundational_flow_reference: workflow_definition, concurrency: concurrency)
  end

  let(:started_metadata) do
    ::Ai::DuoWorkflows::FlowMetadata.started(
      flow_config_id: 'code_review', flow_config_schema_version: 'v1', flow_version: '^4.0.0'
    )
  end

  let(:workflow) do
    build(:duo_workflows_workflow, project: project, user: user, merge_request_id: merge_request.id,
      workflow_definition: workflow_definition, flow_metadata_json: started_metadata)
  end

  let(:save_session) { -> { workflow.save! && nil } }

  subject(:execute) { described_class.new(workflow: workflow).execute { save_session.call } }

  before do
    allow(workflow).to receive(:foundational_flow).and_return(flow)
  end

  def create_session(*traits, revision: nil, **attributes)
    metadata = ::Ai::DuoWorkflows::FlowMetadata.with_revision(started_metadata, revision)

    create(:duo_workflows_workflow, *traits, project: project, user: user, merge_request_id: merge_request.id,
      workflow_definition: workflow_definition, flow_metadata_json: metadata, **attributes)
  end

  shared_examples 'saves the session' do
    it 'saves the session' do
      expect(execute).to be_nil
      expect(workflow).to be_persisted
    end
  end

  shared_examples 'refuses the session' do |holder:|
    it 'refuses the session and names the live one', :aggregate_failures do
      allow(::Gitlab::AppLogger).to receive(:info)

      expect(execute).to have_attributes(error?: true, http_status: :conflict)
      holder_id = (holder && public_send(holder))&.id

      expect(execute.payload).to eq({ reason: :session_in_flight, workflow_id: holder_id }.compact)
      expect(workflow).not_to be_persisted
      expect(::Gitlab::AppLogger).to have_received(:info).with(
        hash_including('message' => 'Duo session refused: a live session holds the resource')
      ).at_least(:once)
    end
  end

  context 'when the flow declares no concurrency' do
    let(:concurrency) { nil }

    before do
      create_session(:running)
    end

    it_behaves_like 'saves the session'

    it 'does not take a lease' do
      expect(::Gitlab::ExclusiveLease).not_to receive(:new)

      execute
    end
  end

  context 'when no session is live' do
    let(:concurrency) { { live_statuses: %i[created running], revision_resolver: revision_resolver } }

    before do
      create_session(:finished)
      create_session(:running, merge_request_id: other_merge_request.id)
    end

    it_behaves_like 'saves the session'

    it 'records the revision the session covers' do
      execute

      expect(::Ai::DuoWorkflows::FlowMetadata.revision(workflow.reload.flow_metadata_json))
        .to eq("rev-#{merge_request.id}-new")
    end
  end

  context 'when a session is live' do
    let!(:live_session) { create_session(:running) }

    it_behaves_like 'refuses the session', holder: :live_session

    context 'when the concurrency flag is off' do
      let(:concurrency) { { live_statuses: %i[created running], feature_flag: :flag_name } }

      before do
        stub_feature_flag_definition(:flag_name)
        stub_feature_flags(flag_name: false)
      end

      it_behaves_like 'saves the session'
    end

    context 'when the live session has a status the flow does not count' do
      let(:concurrency) { { live_statuses: %i[created] } }

      it_behaves_like 'saves the session'
    end

    context 'when the new session is a messaging session' do
      before do
        workflow.messaging_callback_context = { 'adapter' => 'gitlab_duo_note' }
      end

      it_behaves_like 'saves the session'
    end

    context 'when the new session is client-executed' do
      before do
        workflow.execution_mode = :client
      end

      it_behaves_like 'saves the session'
    end

    context 'when the flow does not support the resource type' do
      let(:flow) do
        ::Ai::Catalog::FoundationalFlow.new(
          foundational_flow_reference: workflow_definition,
          concurrency: concurrency,
          supported_resource_types: [::Issue]
        )
      end

      it_behaves_like 'saves the session'
    end
  end

  context 'when only sessions that do not hold the resource are live' do
    before do
      create_session(:running, messaging_callback_context: { 'adapter' => 'gitlab_duo_note' })
      create_session(:running, execution_mode: :client)
      create_session(:running, workflow_definition: 'developer/v1')
    end

    it_behaves_like 'saves the session'
  end

  context 'when the flow tracks revisions without superseding' do
    let(:concurrency) { { live_statuses: %i[created running], revision_resolver: revision_resolver } }
    let!(:live_session) { create_session(:running, revision: 'rev-old') }

    it_behaves_like 'refuses the session', holder: :live_session
  end

  context 'when the flow supersedes live sessions' do
    let_it_be(:requester) { create(:user, developer_of: project) }

    let(:concurrency) { { live_statuses: %i[created running], revision_resolver: revision_resolver, supersede: true } }
    let(:requester_can_stop) { true }
    let(:stop_result) { ServiceResponse.success }
    let(:stop_service) { instance_double(::Ai::DuoWorkflows::UpdateWorkflowStatusService, execute: stop_result) }

    let(:workflow) do
      build(:duo_workflows_workflow, project: project, user: requester, merge_request_id: merge_request.id,
        workflow_definition: workflow_definition, flow_metadata_json: started_metadata)
    end

    subject(:service) { described_class.new(workflow: workflow) }

    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(requester, :stop_duo_workflow, anything)
        .and_return(requester_can_stop)
      allow(::Ai::DuoWorkflows::UpdateWorkflowStatusService).to receive(:new).and_return(stop_service)
    end

    context 'when the live session covers the same revision' do
      let!(:live_session) { create_session(:running, revision: "rev-#{merge_request.id}-new") }

      it_behaves_like 'refuses the session', holder: :live_session
    end

    context 'when the live session covers an unknown revision' do
      let!(:live_session) { create_session(:running) }

      it_behaves_like 'refuses the session', holder: :live_session
    end

    context 'when the live session covers an older revision' do
      let!(:live_session) { create_session(:running, revision: 'rev-old') }

      it_behaves_like 'saves the session'

      it 'stops nothing until the caller supersedes' do
        execute

        expect(::Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to have_received(:new)
      end

      it 'stops the live session as the requester' do
        service.execute { save_session.call }
        service.supersede_live_sessions

        expect(::Ai::DuoWorkflows::UpdateWorkflowStatusService).to have_received(:new)
          .with(workflow: live_session, status_event: 'stop', current_user: requester)
      end

      it 'stops the session as it is now, not as it was before the save' do
        service.execute { save_session.call }
        live_session.update_column(:status, 3)

        service.supersede_live_sessions

        expect(::Ai::DuoWorkflows::UpdateWorkflowStatusService).to have_received(:new)
          .with(hash_including(workflow: have_attributes(status_name: :finished)))
      end

      context 'when the requester cannot stop the live session' do
        let(:requester_can_stop) { false }

        it_behaves_like 'refuses the session', holder: :live_session
      end

      context 'when the live session cannot be stopped' do
        let(:stop_result) { ServiceResponse.error(message: 'Can not update workflow') }

        it 'keeps the new session and logs the failure', :aggregate_failures do
          allow(::Gitlab::AppLogger).to receive(:warn)

          expect(service.execute { save_session.call }).to be_nil
          service.supersede_live_sessions

          expect(::Gitlab::AppLogger).to have_received(:warn).with(hash_including(
            'message' => 'Duo session not superseded',
            'error_message' => 'Can not update workflow',
            'duo_workflow_id' => live_session.id,
            'superseded_by_workflow_id' => workflow.id
          ))
        end
      end

      context 'when stopping the live session raises' do
        before do
          allow(stop_service).to receive(:execute).and_raise(StandardError, 'boom')
        end

        it 'tracks the error instead of raising', :aggregate_failures do
          allow(::Gitlab::AppLogger).to receive(:warn)
          expect(::Gitlab::ErrorTracking).to receive(:track_exception)
            .with(an_instance_of(StandardError), workflow_id: live_session.id, superseded_by_workflow_id: anything)

          service.execute { save_session.call }

          expect { service.supersede_live_sessions }.not_to raise_error
        end
      end

      context 'when the new session cannot be saved' do
        let(:save_error) { ServiceResponse.error(message: 'invalid') }
        let(:save_session) { -> { save_error } }

        it 'returns the error and supersedes nothing', :aggregate_failures do
          expect(service.execute { save_session.call }).to eq(save_error)

          service.supersede_live_sessions

          expect(::Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to have_received(:new)
        end
      end
    end
  end

  describe 'the lease', :clean_gitlab_redis_shared_state do
    let(:lease_key) { "duo_workflows:live_session:#{workflow_definition}:MergeRequest:#{merge_request.id}" }

    def lease_free?
      uuid = ::Gitlab::ExclusiveLease.new(lease_key, timeout: 1).try_obtain
      ::Gitlab::ExclusiveLease.cancel(lease_key, uuid) if uuid

      uuid.present?
    end

    it 'is released after the save' do
      execute

      expect(lease_free?).to be(true)
    end

    it 'is released when the save raises' do
      expect { described_class.new(workflow: workflow).execute { raise StandardError, 'boom' } }
        .to raise_error(StandardError, 'boom')

      expect(lease_free?).to be(true)
    end

    context 'when another request holds it for longer than the wait' do
      before do
        allow_next_instance_of(::Gitlab::ExclusiveLeaseHelpers::SleepingLock) do |lock|
          allow(lock).to receive(:obtain).and_raise(::Gitlab::ExclusiveLeaseHelpers::FailedToObtainLockError)
        end
      end

      it_behaves_like 'refuses the session', holder: nil
    end
  end
end
