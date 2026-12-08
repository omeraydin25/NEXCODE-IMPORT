# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::FixLoop::PipelineFixRunService, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:reviewer) { create(:user, :duo_code_review_bot, username: 'GitLabDuo') }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:pipeline) { create(:ci_pipeline, :failed, project: project) }
  let_it_be(:review_session) { create(:duo_workflows_workflow, project: project) }
  let_it_be(:trigger) { create(:ai_flow_trigger, project: project) }

  let(:config) { instance_double(Ai::FlowTriggers::FixLoop::Config, max_fix_runs: 3) }
  let(:check_result) do
    ServiceResponse.success(payload: { trigger: trigger, parent_workflow: review_session, reviewer: reviewer })
  end

  let(:run_service) { instance_double(Ai::FlowTriggers::RunService, execute: ServiceResponse.success) }
  let(:stop_service) { instance_double(Ai::FlowTriggers::FixLoop::StopService, execute: ServiceResponse.success) }

  subject(:result) { described_class.new(merge_request, pipeline: pipeline, reviewer: reviewer).execute }

  before do
    allow(Ai::FlowTriggers::FixLoop).to receive(:flow_trigger_for)
      .with(merge_request, action: 'pipeline_failed').and_return(trigger)
    allow_next_instance_of(Ai::FlowTriggers::FixLoop::PipelineFixRunCheck) do |check|
      allow(check).to receive(:execute).and_return(check_result)
    end
    allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
    allow(Ai::FlowTriggers::FixLoop).to receive(:add_inherited_service_account)
    allow(Ai::FlowTriggers::FixLoop::StopService).to receive(:new).and_return(stop_service)
  end

  def expect_note(reason, details = {})
    expect(Ai::FlowTriggers::FixLoop::StopService).to have_received(:new)
      .with(merge_request, service_account: trigger.service_account, reason: reason, details: details)
  end

  it 'starts a fix run for the failed pipeline, and tells why', :aggregate_failures do
    expect(result).to be_success

    expect(Ai::FlowTriggers::RunService).to have_received(:new).with(project: project, flow_trigger: trigger,
      current_user: reviewer, resource: merge_request, parent_workflow: review_session,
      billing_subject: :service_account)
    expect(run_service).to have_received(:execute).with(input: merge_request.iid.to_s, event: :merge_request,
      action: 'pipeline_failed', reviewer_username: 'GitLabDuo', reviewer_approved: true,
      pipeline_url: Gitlab::UrlBuilder.build(pipeline))
    expect_note(:pipeline_fix_run_started, reviewer: reviewer, pipeline: pipeline)
  end

  context 'without the user of an approval event' do
    subject(:result) { described_class.new(merge_request, pipeline: pipeline).execute }

    it 'starts the fix run for the reviewer that the check finds', :aggregate_failures do
      expect_next_instance_of(Ai::FlowTriggers::FixLoop::PipelineFixRunCheck,
        merge_request, pipeline: pipeline, reviewer: nil) do |check|
        expect(check).to receive(:execute).and_return(check_result)
      end

      expect(result).to be_success
      expect(Ai::FlowTriggers::RunService).to have_received(:new).with(hash_including(current_user: reviewer))
      expect_note(:pipeline_fix_run_started, reviewer: reviewer, pipeline: pipeline)
    end
  end

  context 'when no flow trigger runs on a failed pipeline' do
    before do
      allow(Ai::FlowTriggers::FixLoop).to receive(:flow_trigger_for).and_return(nil)
    end

    it 'takes no lease and runs no check', :aggregate_failures do
      expect(Gitlab::ExclusiveLease).not_to receive(:new)
      expect(Ai::FlowTriggers::FixLoop::PipelineFixRunCheck).not_to receive(:new)

      expect(result.reason).to eq(:no_flow_trigger)
    end
  end

  it 'adds the service account of an inherited flow trigger before the note' do
    expect(Ai::FlowTriggers::FixLoop).to receive(:add_inherited_service_account).with(trigger, project).ordered
    expect(Ai::FlowTriggers::FixLoop::StopService).to receive(:new).ordered.and_return(stop_service)

    result
  end

  context 'when the run does not start' do
    let(:run_service) do
      instance_double(Ai::FlowTriggers::RunService, execute: ServiceResponse.error(message: 'No runner'))
    end

    it 'stops the fix loop', :aggregate_failures do
      expect(result).to be_error
      expect_note(:fix_run_not_started)
    end
  end

  context 'when the run raises' do
    before do
      allow(run_service).to receive(:execute).and_raise(StandardError, 'Gitaly is down')
    end

    it 'tracks the error and stops the fix loop', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(instance_of(StandardError), flow_trigger_id: trigger.id, merge_request_id: merge_request.id)

      expect(result).to be_error
      expect_note(:fix_run_not_started)
    end
  end

  context 'when the loop reached max_fix_runs' do
    let(:check_result) do
      ServiceResponse.error(message: 'Fix loop reached max_fix_runs.', reason: :max_fix_runs,
        payload: { config: config, trigger: trigger, reviewer: reviewer })
    end

    it 'stops the fix loop and starts no run', :aggregate_failures do
      expect(result.reason).to eq(:max_fix_runs)
      expect_note(:pipeline_max_fix_runs, reviewer: reviewer, pipeline: pipeline, max_fix_runs: 3)
      expect(Ai::FlowTriggers::RunService).not_to have_received(:new)
    end
  end

  context 'when the check starts no fix run' do
    let(:check_result) do
      ServiceResponse.error(message: 'A fix run started after the approval.', reason: :fix_run_after_approval)
    end

    it 'returns the reason of the check, without a note', :aggregate_failures do
      expect(result.reason).to eq(:fix_run_after_approval)
      expect(Ai::FlowTriggers::RunService).not_to have_received(:new)
      expect(Ai::FlowTriggers::FixLoop::StopService).not_to have_received(:new)
    end
  end

  context 'when another job holds the lease of the merge request', :clean_gitlab_redis_shared_state do
    before do
      Gitlab::ExclusiveLease.new(Ai::FlowTriggers::FixLoop.lease_key(merge_request), timeout: 1.minute).try_obtain
    end

    it 'raises an error that retries the job, and starts no run', :aggregate_failures do
      expect { result }.to raise_error(Ai::FlowTriggers::FixLoop::LeaseTakenError,
        "Another job holds the lease for merge request #{merge_request.id}.")
      expect(Ai::FlowTriggers::RunService).not_to have_received(:new)
    end
  end
end
