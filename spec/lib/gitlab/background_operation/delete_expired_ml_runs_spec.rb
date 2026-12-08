# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundOperation::DeleteExpiredMlRuns, :aggregate_failures, feature_category: :mlops do
  let_it_be(:project) { create(:project) }
  let_it_be(:experiment) { create(:ml_experiments, project: project) }

  let_it_be(:expired_run) do
    create(:ml_candidates, :with_metrics_and_params, :with_metadata, :with_generic_package,
      experiment: experiment, project: project, created_at: 731.days.ago, updated_at: 731.days.ago)
  end

  let_it_be(:expired_run_2) do
    create(:ml_candidates, experiment: experiment, project: project, created_at: 731.days.ago,
      updated_at: 731.days.ago)
  end

  let_it_be(:run_with_model_version) do
    create(:ml_model_versions, model: create(:ml_models, project: project)).candidate.tap do |candidate|
      candidate.update_columns(created_at: 731.days.ago, updated_at: 731.days.ago)
    end
  end

  let_it_be(:recently_updated_run) do
    create(:ml_candidates, experiment: experiment, project: project, created_at: 731.days.ago, updated_at: 1.day.ago)
  end

  let_it_be(:new_run) { create(:ml_candidates, experiment: experiment, project: project) }

  let(:first_deletion_at) { 1.day.ago }
  let(:operation) do
    described_class.new(
      min_cursor: [Ml::Candidate.minimum(:id)],
      max_cursor: [Ml::Candidate.maximum(:id)],
      batch_table: :ml_candidates,
      batch_column: :id,
      sub_batch_size: 1,
      pause_ms: 0,
      connection: ::ApplicationRecord.connection
    )
  end

  let(:expired_runs) { [expired_run, expired_run_2] }
  let(:kept_runs) { [run_with_model_version, recently_updated_run, new_run] }

  let(:stub_retention_settings) { true }

  before do
    stub_const('Ml::DeleteRunsService::BATCH_PAUSE', 0)
    next unless stub_retention_settings

    stub_application_setting(
      ml_experiment_tracking_run_retention_days: 730,
      ml_experiment_tracking_run_first_deletion_at: first_deletion_at
    )
  end

  shared_examples 'deletes no run' do
    it 'deletes no run' do
      expect { operation.perform }.not_to change { Ml::Candidate.count }
    end

    it 'finds no batch' do
      strategy = Gitlab::Database::Batch::Strategies::PrimaryKey.new(connection: ::ApplicationRecord.connection)

      expect(strategy.next_batch(:ml_candidates, batch_min_value: [Ml::Candidate.minimum(:id)], batch_size: 10,
        job_class: described_class)).to be_nil
    end
  end

  describe '#perform' do
    it 'deletes the runs older than the period that no model version uses, with their data' do
      operation.perform

      expect(Ml::Candidate.id_in(expired_runs)).to be_empty
      expect(Ml::Candidate.id_in(kept_runs).count).to eq(3)
      expect(Ml::CandidateMetric.where(candidate_id: expired_run.id)).to be_empty
      expect(expired_run.package.reload).to be_pending_destruction
    end

    it 'finds the batch bounds of the expired runs only' do
      strategy = Gitlab::Database::Batch::Strategies::PrimaryKey.new(connection: ::ApplicationRecord.connection)

      expect(strategy.next_batch(:ml_candidates, batch_min_value: [Ml::Candidate.minimum(:id)], batch_size: 10,
        job_class: described_class)).to eq([[expired_run.id], [expired_run_2.id]])
    end

    context 'when a run is updated after the batch query' do
      before do
        allow(Ml::DeleteRunsService).to receive(:new).and_wrap_original do |original, candidates, **kwargs|
          Ml::Candidate.id_in(expired_run).update_all(updated_at: Time.current)
          original.call(candidates, **kwargs)
        end
      end

      it 'keeps the run' do
        expect { operation.perform }.not_to change { Ml::Candidate.exists?(expired_run.id) }

        expect(Ml::Candidate.exists?(expired_run_2.id)).to be(false)
        expect(expired_run.package.reload).to be_default
      end
    end

    context 'when the runs of a sub-batch are deleted before it reads them' do
      before do
        allow(Ml::DeleteRunsService).to receive(:new).and_wrap_original do |original, candidates, **kwargs|
          Ml::Candidate.id_in(expired_run_2).delete_all
          original.call(candidates, **kwargs)
        end
      end

      it 'skips the empty sub-batch' do
        operation.perform

        expect(Ml::DeleteRunsService).to have_received(:new).once
        expect(Ml::Candidate.id_in(expired_runs)).to be_empty
      end
    end

    context 'when the job runs out of time after the first sub-batch' do
      before do
        allow(Gitlab::Metrics::RuntimeLimiter).to receive(:new).and_call_original
        allow_next_instance_of(Gitlab::Metrics::RuntimeLimiter, described_class::MAX_RUNTIME) do |limiter|
          allow(limiter).to receive(:over_time?) { !Ml::Candidate.exists?(expired_run.id) }
        end
      end

      it 'leaves the rest of its batch for the next run of the operation and logs it' do
        allow(Gitlab::AppLogger).to receive(:info).and_call_original

        expect { operation.perform }.to change { Ml::Candidate.exists?(expired_run.id) }.to(false)
          .and not_change { Ml::Candidate.exists?(expired_run_2.id) }

        expect(Gitlab::AppLogger).to have_received(:info)
          .with(hash_including(stop_reason: 'runtime', last_processed_id: expired_run.id))
      end
    end

    context 'when an expired run has a higher id than a newer expired run' do
      let!(:newer_expired_run) do
        create(:ml_candidates, experiment: experiment, project: project, created_at: 730.days.ago - 1.minute,
          updated_at: 730.days.ago - 1.minute)
      end

      let!(:older_run_with_higher_id) do
        create(:ml_candidates, experiment: experiment, project: project, created_at: 730.days.ago - 2.minutes,
          updated_at: 730.days.ago - 2.minutes)
      end

      it 'deletes both when a run created within the margin after the cutoff raises the id bound' do
        run_within_margin = create(:ml_candidates, experiment: experiment, project: project,
          created_at: 730.days.ago + 10.minutes, updated_at: 730.days.ago + 10.minutes)

        operation.perform

        expect(Ml::Candidate.id_in([newer_expired_run, older_run_with_higher_id])).to be_empty
        expect(Ml::Candidate.exists?(run_within_margin.id)).to be(true)
      end

      it 'leaves the run with the higher id until the id bound passes it' do
        expect { operation.perform }.not_to change { Ml::Candidate.exists?(older_run_with_higher_id.id) }

        expect(Ml::Candidate.exists?(newer_expired_run.id)).to be(false)
      end
    end

    context 'when the sub-batches reach the row budget of the job' do
      before do
        # The first run has 1 package, 2 metrics, 2 params and 2 metadata rows.
        stub_const("#{described_class}::MAX_ROWS", 8)
      end

      it 'stops after the sub-batch that reaches the budget and logs where it stopped' do
        allow(Gitlab::AppLogger).to receive(:info).and_call_original

        expect { operation.perform }.to change { Ml::Candidate.exists?(expired_run.id) }.to(false)
          .and not_change { Ml::Candidate.exists?(expired_run_2.id) }

        expect(Gitlab::AppLogger).to have_received(:info).with(hash_including(
          Labkit::Fields::LOG_MESSAGE => 'ML runs left for the next run of the retention operation',
          stop_reason: 'row_budget', last_processed_id: expired_run.id, deleted_rows: 7, marked_rows: 1
        ))
      end
    end

    context 'when the sub-batches reach the marking budget of the job' do
      let(:package) { create(:generic_package, project: project) }

      let!(:expired_run_3) do
        create(:ml_candidates, experiment: experiment, project: project, created_at: 731.days.ago,
          updated_at: 731.days.ago)
      end

      before do
        stub_const("#{described_class}::MAX_MARKED_ROWS", 2)
        Ml::Candidate.id_in(expired_run_2).update_all(package_id: package.id)
      end

      it 'stops after the sub-batch that reaches the budget' do
        expect { operation.perform }.to change { Ml::Candidate.exists?(expired_run.id) }.to(false)
          .and change { Ml::Candidate.exists?(expired_run_2.id) }.to(false)
          .and not_change { Ml::Candidate.exists?(expired_run_3.id) }

        expect(package.reload).to be_pending_destruction
      end
    end

    context 'when less than one period has passed since retention was turned on' do
      let(:first_deletion_at) { 1.day.from_now }

      it_behaves_like 'deletes no run'
    end

    context 'when the first deletion time is not set' do
      let(:first_deletion_at) { nil }

      it_behaves_like 'deletes no run'
    end

    context 'when retention is off' do
      before do
        stub_application_setting(ml_experiment_tracking_run_retention_days: 0)
      end

      let(:first_deletion_at) { nil }

      it_behaves_like 'deletes no run'
    end

    context 'when the period is 0 but the start time is still set' do
      let(:stub_retention_settings) { false }

      before do
        stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
        create(:application_setting).update_column(:ml_settings, {
          'ml_experiment_tracking_run_retention_days' => 0,
          'ml_experiment_tracking_run_retention_enabled_at' => 3.years.ago
        })
      end

      it_behaves_like 'deletes no run'
    end

    context 'when ml_delete_expired_experiment_runs is disabled' do
      before do
        stub_feature_flags(ml_delete_expired_experiment_runs: false)
      end

      it_behaves_like 'deletes no run'
    end
  end
end
