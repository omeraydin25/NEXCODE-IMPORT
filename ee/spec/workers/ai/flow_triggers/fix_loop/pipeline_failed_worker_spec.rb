# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::FixLoop::PipelineFailedWorker, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be_with_reload(:pipeline) do
    create(:ci_pipeline, :failed, project: project, source: :merge_request_event, merge_request: merge_request)
  end

  let(:service_response) { ServiceResponse.success }
  let(:service) { instance_double(Ai::FlowTriggers::FixLoop::PipelineFixRunService, execute: service_response) }
  let(:worker) { described_class.new }

  before_all do
    create(:ai_flow_trigger, project: project, event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]])
  end

  before do
    stub_licensed_features(ai_catalog: true)
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [pipeline.id] }
  end

  it 'retries lock contention after the lease expires and uses the default backoff for other errors',
    :aggregate_failures do
    retry_in = described_class.sidekiq_retry_in_block

    expect(retry_in.call(1, Ai::FlowTriggers::FixLoop::LeaseTakenError.new, {}))
      .to eq(Ai::FlowTriggers::FixLoop::LEASE_TTL.to_i)
    expect(retry_in.call(1, StandardError.new, {})).to be_nil
  end

  it 'does not inherit the composite identity of the enqueuing context' do
    expect(described_class.skip_composite_identity_passthrough?).to be(true)
  end

  it 'does not defer on database health signals' do
    expect(described_class.defer_on_database_health_signal?).to be(false)
  end

  describe '.queue_for' do
    before do
      allow(described_class).to receive(:perform_async)
    end

    shared_examples 'queues no job' do
      it 'queues no job' do
        described_class.queue_for(pipeline)

        expect(described_class).not_to have_received(:perform_async)
      end
    end

    it 'queues a job for a failed pipeline of a project with a flow trigger on merge request events' do
      described_class.queue_for(pipeline)

      expect(described_class).to have_received(:perform_async).with(pipeline.id)
    end

    context 'with a branch pipeline' do
      let_it_be(:pipeline) { create(:ci_pipeline, :failed, project: project, source: :push) }

      it 'queues a job, because a branch pipeline can be the head pipeline' do
        described_class.queue_for(pipeline)

        expect(described_class).to have_received(:perform_async).with(pipeline.id)
      end
    end

    context 'when the pipeline did not fail' do
      before do
        pipeline.update!(status: :running)
      end

      it_behaves_like 'queues no job'

      it 'makes no query, because the hooks job runs for each status of each pipeline' do
        expect(ActiveRecord::QueryRecorder.new { described_class.queue_for(pipeline) }.count).to eq(0)
      end
    end

    context 'when the pipeline is a child pipeline' do
      let_it_be(:pipeline) { create(:ci_pipeline, :failed, project: project, source: :parent_pipeline) }

      it_behaves_like 'queues no job'
    end

    context 'when no flow trigger of the project starts on merge request events' do
      let_it_be(:pipeline) { create(:ci_pipeline, :failed, project: create(:project, :in_group)) }

      it_behaves_like 'queues no job'

      it 'makes one query, because most projects have no such flow trigger' do
        expect(ActiveRecord::QueryRecorder.new { described_class.queue_for(pipeline) }.count).to eq(1)
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(dap_software_factory: false)
      end

      it_behaves_like 'queues no job'
    end

    context 'when the AI Catalog is not available' do
      before do
        stub_licensed_features(ai_catalog: false)
      end

      it_behaves_like 'queues no job'
    end

    context 'when dap_software_factory is enabled for the project only' do
      before do
        stub_feature_flags(dap_software_factory: project)
      end

      it 'queues a job' do
        described_class.queue_for(pipeline)

        expect(described_class).to have_received(:perform_async).with(pipeline.id)
      end
    end
  end

  describe '#perform' do
    before do
      allow(Ai::FlowTriggers::FixLoop::PipelineFixRunService).to receive(:new).and_return(service)
    end

    def perform
      worker.perform(pipeline.id)
    end

    it 'checks each open merge request of the pipeline' do
      perform

      expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).to have_received(:new)
        .with(merge_request, pipeline: pipeline)
    end

    context 'with more merge requests for the commit of the pipeline' do
      let_it_be(:other_merge_request) do
        create(:merge_request, source_project: project, target_project: project, source_branch: 'other-branch')
      end

      let(:error_service) do
        instance_double(Ai::FlowTriggers::FixLoop::PipelineFixRunService,
          execute: ServiceResponse.error(message: 'Merge request is a draft.', reason: :draft))
      end

      before do
        allow(Ci::Pipeline).to receive(:find_by_id).with(pipeline.id).and_return(pipeline)
        allow(pipeline).to receive(:all_merge_requests).and_return(
          MergeRequest.id_in([merge_request.id, other_merge_request.id]).order(:id)
        )
        allow(Ai::FlowTriggers::FixLoop::PipelineFixRunService).to receive(:new)
          .with(other_merge_request, pipeline: pipeline).and_return(error_service)
      end

      it 'checks each open merge request, after a success too', :aggregate_failures do
        perform

        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).to have_received(:new)
          .with(merge_request, pipeline: pipeline)
        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).to have_received(:new)
          .with(other_merge_request, pipeline: pipeline)
      end
    end

    # `queue_for` checks only the trigger and the flag of the fork, so the job skips the merge request into the
    # upstream project.
    context 'with a branch pipeline in a fork' do
      include ProjectForksHelper

      let_it_be(:upstream) { create(:project, :repository, :in_group) }
      let_it_be(:fork) { fork_project(upstream, nil, repository: true) }
      let_it_be(:merge_request_in_fork) do
        create(:merge_request, source_project: fork, target_project: fork,
          source_branch: 'feature', target_branch: 'master')
      end

      let_it_be(:merge_request_into_upstream) do
        create(:merge_request, source_project: fork, target_project: upstream,
          source_branch: 'feature', target_branch: 'master')
      end

      let_it_be(:pipeline) do
        create(:ci_pipeline, :failed, project: fork, source: :push, ref: 'feature',
          sha: merge_request_in_fork.diff_head_sha)
      end

      it 'checks only the merge request into the project of the pipeline', :aggregate_failures do
        expect(pipeline.all_merge_requests).to contain_exactly(merge_request_in_fork, merge_request_into_upstream)

        perform

        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).to have_received(:new)
          .with(merge_request_in_fork, pipeline: pipeline)
        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).not_to have_received(:new)
          .with(merge_request_into_upstream, pipeline: pipeline)
      end
    end

    context 'when the check starts no fix run' do
      let(:service_response) do
        ServiceResponse.error(message: 'Reviewer does not approve the last push.', reason: :not_approved)
      end

      it 'logs the reason' do
        expect(worker.logger).to receive(:info).with(hash_including(
          'message' => 'Fix loop pipeline fix run not started: Reviewer does not approve the last push.',
          'reason' => :not_approved,
          'merge_request_id' => merge_request.id,
          'pipeline_id' => pipeline.id
        ))

        perform
      end
    end

    context 'when the merge request is closed' do
      before do
        merge_request.close!
      end

      it 'does not check it' do
        perform

        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).not_to have_received(:new)
      end
    end

    context 'when a retry runs the pipeline again' do
      before do
        pipeline.update!(status: :running)
      end

      it 'does not check the merge request' do
        perform

        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).not_to have_received(:new)
      end
    end

    context 'when the pipeline no longer exists' do
      it 'does not check a merge request' do
        worker.perform(non_existing_record_id)

        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).not_to have_received(:new)
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(dap_software_factory: false)
      end

      it 'does not check the merge request' do
        perform

        expect(Ai::FlowTriggers::FixLoop::PipelineFixRunService).not_to have_received(:new)
      end
    end
  end
end
