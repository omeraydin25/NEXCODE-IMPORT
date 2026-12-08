# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Workloads::Workload, feature_category: :continuous_integration do
  subject(:workload) { create(:ci_workload) }

  it { is_expected.to belong_to(:project) }

  it 'belongs to a pipeline through composite keys, as the inverse of its workload' do
    is_expected.to belong_to(:pipeline).class_name('Ci::Pipeline')
      .with_query_constraints([:pipeline_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:workload)
  end

  it 'has many variable_inclusions with composite keys' do
    is_expected.to have_many(:variable_inclusions).class_name('Ci::Workloads::VariableInclusions')
      .with_query_constraints([:workload_id, :partition_id]).with_primary_key([:id, :partition_id])
      .inverse_of(:workload)
  end

  it { is_expected.to validate_presence_of(:partition_id) }
  it { is_expected.to validate_presence_of(:pipeline) }
  it { is_expected.to validate_presence_of(:project) }

  context 'with loose foreign key on ci_stages.project_id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let!(:parent) { create(:project) }
      let!(:model) { create(:ci_workload, project: parent) }
    end
  end

  describe '#failure_reason' do
    context 'when the pipeline has no job' do
      it 'returns nil' do
        expect(workload.failure_reason).to be_nil
      end
    end

    context 'when the last job succeeded' do
      let!(:job) { create(:ci_build, :success, pipeline: workload.pipeline) }

      it 'returns nil' do
        expect(workload.failure_reason).to be_nil
      end
    end

    context 'when the last job failed' do
      let!(:job) { create(:ci_build, :failed, pipeline: workload.pipeline, failure_reason: :script_failure) }

      it 'returns its failure reason' do
        expect(workload.failure_reason).to eq('script_failure')
      end
    end

    context 'when an earlier job failed but the last one succeeded' do
      let!(:failed_job) { create(:ci_build, :failed, pipeline: workload.pipeline, failure_reason: :script_failure) }
      let!(:successful_job) { create(:ci_build, :success, pipeline: workload.pipeline) }

      it 'returns nil' do
        expect(workload.failure_reason).to be_nil
      end
    end
  end

  describe '#runtime_status' do
    before do
      workload.pipeline.update_columns(status: :failed)
    end

    it 'returns the status of the runtime executing the workload' do
      expect(workload.runtime_status).to eq('failed')
    end
  end

  describe '#duration' do
    before do
      workload.pipeline.update_columns(duration: 42)
    end

    it 'returns how long the workload ran for' do
      expect(workload.duration).to eq(42)
    end
  end

  describe '#log_context' do
    let!(:job) { create(:ci_build, pipeline: workload.pipeline, runner: create(:ci_runner)) }

    before do
      workload.pipeline.update_columns(status: :failed, duration: 42)
    end

    it 'exposes the runtime details consumers log' do
      expect(workload.log_context).to eq(
        pipeline_id: workload.pipeline.id,
        pipeline_status: 'failed',
        pipeline_duration: 42,
        runner_id: job.runner_id
      )
    end
  end

  describe '#started_at' do
    it 'is nil before the job exists' do
      expect(workload.started_at).to be_nil
    end

    context 'when the job has started' do
      let!(:job) { create(:ci_build, :running, pipeline: workload.pipeline, started_at: 1.minute.ago) }

      it 'is when the job started' do
        expect(workload.started_at).to eq(job.reload.started_at)
      end
    end
  end

  describe '#has_variable?' do
    it 'is false before the job exists' do
      expect(workload.has_variable?('GIT_STRATEGY')).to be(false)
    end

    context 'when the job exists' do
      before do
        create(:ci_build, pipeline: workload.pipeline, yaml_variables: [{ key: 'GIT_STRATEGY', value: 'empty' }])
      end

      it 'is whether the job was created with the variable', :aggregate_failures do
        expect(workload.has_variable?('GIT_STRATEGY')).to be(true)
        expect(workload.has_variable?('GIT_DEPTH')).to be(false)
      end
    end

    context 'when the job has no variables' do
      before do
        create(:ci_build, pipeline: workload.pipeline, yaml_variables: nil)
      end

      it { expect(workload.has_variable?('GIT_STRATEGY')).to be(false) }
    end
  end

  describe '#variable_value' do
    it 'is nil before the job exists' do
      expect(workload.variable_value('GIT_STRATEGY')).to be_nil
    end

    context 'when the job exists' do
      before do
        create(:ci_build, pipeline: workload.pipeline, yaml_variables: [{ key: 'GIT_STRATEGY', value: 'empty' }])
      end

      it 'is the value the job was created with', :aggregate_failures do
        expect(workload.variable_value('GIT_STRATEGY')).to eq('empty')
        expect(workload.variable_value('GIT_DEPTH')).to be_nil
      end
    end

    context 'when the job has no variables' do
      before do
        create(:ci_build, pipeline: workload.pipeline, yaml_variables: nil)
      end

      it { expect(workload.variable_value('GIT_STRATEGY')).to be_nil }
    end
  end

  describe '#logs_url' do
    context 'when pipeline has logs' do
      let!(:log) { create(:ci_build, pipeline: workload.pipeline) }

      it 'returns the log url' do
        allow(Gitlab::Routing).to receive_message_chain(:url_helpers, :project_job_url)
          .with(workload.project, log).and_return('log-url')

        expect(workload.logs_url).to eq('log-url')
      end
    end

    context 'when pipeline has no logs' do
      it 'returns nil' do
        expect(workload.logs_url).to be_nil
      end
    end

    context 'when pipeline has multiple logs' do
      let!(:second_job) { create(:ci_build, pipeline: workload.pipeline) }
      let!(:first_job) { create(:ci_build, pipeline: workload.pipeline) }

      it 'returns the url of the first job by id' do
        allow(Gitlab::Routing).to receive_message_chain(:url_helpers, :project_job_url)
          .with(workload.project, second_job).and_return('logs-url')

        expect(workload.logs_url).to eq('logs-url')
      end
    end

    context 'when the earliest job was retried' do
      let!(:retried_job) { create(:ci_build, :retried, pipeline: workload.pipeline) }
      let!(:latest_job) { create(:ci_build, pipeline: workload.pipeline) }

      it 'returns the url of the non-retried job' do
        allow(Gitlab::Routing).to receive_message_chain(:url_helpers, :project_job_url)
          .with(workload.project, latest_job).and_return('logs-url')

        expect(workload.logs_url).to eq('logs-url')
      end
    end
  end

  describe 'state transitions' do
    let(:workload_for_aasm) { build(:ci_workload) }

    using RSpec::Parameterized::TableSyntax
    where(:status, :can_finish, :can_drop) do
      0 | true  | true
      3 | false | true
      4 | true  | false
    end

    with_them do
      it 'adheres to state machine rules', :aggregate_failures do
        workload_for_aasm.status = status

        expect(workload_for_aasm.can_finish?).to eq(can_finish)
        expect(workload_for_aasm.can_drop?).to eq(can_drop)
      end
    end

    describe 'cleanup refs after transition to finished or failed' do
      let_it_be(:project) { create(:project, :small_repo) }
      let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
      let_it_be(:ref_path) { 'refs/workloads/7db' }
      # `freeze: false` is required in this spec: one or more `let_it_be` subjects
      # cannot be frozen by default (deep_freeze traversal failure, a non-AR
      # subject, or an in-memory mutation that survives reload/refind). Do not
      # drop these opt-outs or convert them to `let_it_be_with_reload`/`refind`
      # (see gitlab-org/gitlab#602925).
      let_it_be(:workload, freeze: false) do
        create(:ci_workload, project: project, pipeline: pipeline, branch_name: ref_path)
      end

      let(:pending_deletions) do
        BatchedGitRefUpdates::Deletion.status_pending.for_project(project.id).where(ref: ref_path)
      end

      before do
        # the shared workload keeps its in-memory status between examples; the DB rollback does not reset it
        workload.reload
        project.repository.create_ref(project.commit.id, ref_path)
      end

      context 'when workload finishes' do
        it 'schedules the workload ref for batched deletion' do
          expect { workload.finish! }.to change { pending_deletions.count }.by(1)
        end
      end

      context 'when workload fails' do
        it 'schedules the workload ref for batched deletion' do
          expect { workload.drop! }.to change { pending_deletions.count }.by(1)
        end
      end

      context 'with batched deletion disabled' do
        before do
          stub_feature_flags(workloads_delete_gitaly_refs_in_batches: false)
        end

        it 'deletes the workload ref when the workload finishes' do
          # the reload above re-fetches the association, so stub the repository the model uses
          expect(workload.project.repository).to receive(:delete_refs).with(workload.ref_path)

          workload.finish!
        end
      end
    end
  end

  describe '.workload_ref?' do
    it 'returns true for workload refs' do
      expect(described_class.workload_ref?("refs/#{Repository::REF_WORKLOADS}/123")).to be true
    end

    it 'returns false for non-workload refs' do
      expect(described_class.workload_ref?('refs/heads/main')).to be false
      expect(described_class.workload_ref?('refs/tags/v1.0')).to be false
      expect(described_class.workload_ref?('refs/merge-requests/1/head')).to be false
    end
  end

  describe '#cleanup_refs' do
    let_it_be(:project) { create(:project, :small_repo) }
    let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
    let(:ref_path) { 'refs/workloads/test123' }
    let(:workload) { create(:ci_workload, project: project, pipeline: pipeline, branch_name: ref_path) }

    context 'when ref exists' do
      before do
        project.repository.create_ref(project.commit.id, ref_path)
      end

      let(:pending_deletions) { BatchedGitRefUpdates::Deletion.status_pending.for_project(project.id) }

      it 'schedules the ref for batched deletion' do
        expect(project.repository).not_to receive(:delete_refs)

        expect { workload.send(:cleanup_refs) }.to change { pending_deletions.where(ref: ref_path).count }.by(1)
      end

      context 'with batched deletion disabled' do
        before do
          stub_feature_flags(workloads_delete_gitaly_refs_in_batches: false)
        end

        it 'deletes the ref' do
          expect(project.repository).to receive(:delete_refs).with(ref_path)

          expect { workload.send(:cleanup_refs) }.not_to change { pending_deletions.count }
        end
      end
    end

    context 'when ref does not exist' do
      let(:ref_path) { 'refs/workloads/non-existent-ref' }

      it 'returns early without attempting to delete' do
        expect(project.repository).not_to receive(:delete_refs)

        workload.send(:cleanup_refs)
      end
    end

    context 'when ref is a branch' do
      let(:ref_path) { 'workloads/123' }

      before do
        project.repository.create_branch(ref_path, project.default_branch)
      end

      it 'does not delete the branch' do
        expect(project.repository).not_to receive(:delete_refs).with(ref_path)

        workload.send(:cleanup_refs)
      end
    end

    context 'when deletion raises an error' do
      before do
        stub_feature_flags(workloads_delete_gitaly_refs_in_batches: false)
        project.repository.create_ref(project.commit.id, ref_path)
        allow(project.repository).to receive(:delete_refs).and_raise(StandardError, 'Deletion failed')
      end

      it 'logs the error' do
        expect(Gitlab::AppLogger).to receive(:error).with("Failed to cleanup workload ref #{ref_path}: Deletion failed")

        workload.send(:cleanup_refs)
      end
    end
  end
end
