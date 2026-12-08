# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ml::DeleteExperimentRunsService, :aggregate_failures, feature_category: :mlops do
  let_it_be(:project) { create(:project) }
  let_it_be(:other_candidate) { create(:ml_candidates, :with_metrics_and_params, project: project) }

  let(:experiment) { create(:ml_experiments, project: project) }
  let!(:candidates) do
    create_list(:ml_candidates, 3, :with_metrics_and_params, :with_metadata, experiment: experiment, project: project)
  end

  let(:max_rows) { 1_000 }
  let(:max_marked_rows) { 1_000 }
  let(:runtime_limiter) { Gitlab::Metrics::RuntimeLimiter.new(1.minute) }
  let(:service) do
    described_class.new(experiment, max_rows: max_rows, max_marked_rows: max_marked_rows,
      runtime_limiter: runtime_limiter)
  end

  before do
    stub_const("Ml::DeleteRunsService::BATCH_PAUSE", 0)
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    it 'deletes the runs and their metrics, params and metadata, and keeps the experiment' do
      candidate_ids = candidates.map(&:id)

      expect(execute.payload).to eq(completed: true)

      expect(Ml::Candidate.where(id: candidate_ids)).to be_empty
      expect(Ml::CandidateMetric.where(candidate_id: candidate_ids)).to be_empty
      expect(Ml::CandidateParam.where(candidate_id: candidate_ids)).to be_empty
      expect(Ml::CandidateMetadata.where(candidate_id: candidate_ids)).to be_empty
      expect(other_candidate.reload.metrics.count).to eq(2)
      expect(experiment.reload).to be_present
      expect(service.deleted_rows).to eq(21)
    end

    it 'deletes the runs in batches' do
      stub_const("#{described_class}::BATCH_SIZE", 2)

      recorder = ActiveRecord::QueryRecorder.new { execute }

      expect(recorder.log.grep(/\ADELETE FROM "ml_candidates"/).size).to eq(2)
    end

    it 'marks the artifact packages of the runs for destruction' do
      package = create(:ml_candidates, :with_generic_package, experiment: experiment, project: project).package

      expect { execute }.to change { package.reload.status }.to('pending_destruction')
    end

    context 'when the batches reach max_marked_rows' do
      let(:max_marked_rows) { 4 }

      before do
        stub_const("#{described_class}::BATCH_SIZE", 1)
        experiment.candidates.each do |candidate|
          candidate.update!(package: create(:generic_package, project: project))
          create_list(:package_file, 2, package: candidate.package)
        end
      end

      it 'stops after the batch that reaches the budget' do
        expect { execute }.to change { experiment.candidates.count }.from(3).to(1)

        expect(execute.payload).to eq(completed: false)
        expect(service.marked_rows).to eq(6)
      end
    end

    context 'when the deletion reaches max_rows' do
      let(:max_rows) { 7 }

      before do
        stub_const("#{described_class}::BATCH_SIZE", 1)
      end

      it 'stops after the batch that reaches the limit' do
        expect { execute }.to change { experiment.candidates.count }.from(3).to(2)

        expect(execute.payload).to eq(completed: false)
        expect(service.deleted_rows).to eq(7)
      end
    end

    context 'when the deletion runs out of time after a batch completes' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 1)
        candidates.each { |candidate| create(:ml_candidate_latest_metrics, metric: candidate.metrics.first) }

        batches = 0
        allow(Ml::DeleteRunsService).to receive(:new).and_wrap_original do |original, *args, **kwargs|
          batches += 1
          original.call(*args, **kwargs)
        end
        allow(runtime_limiter).to receive(:over_time?) { batches > 1 }
      end

      it 'stops before the first statement of the next batch' do
        expect { execute }.to change { experiment.candidates.count }.from(3).to(2)
          .and change { Ml::CandidateLatestMetric.where(candidate: candidates).count }.from(3).to(2)

        expect(execute.payload).to eq(completed: false)
      end
    end
  end
end
