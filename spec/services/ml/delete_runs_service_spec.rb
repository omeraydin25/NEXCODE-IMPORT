# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ml::DeleteRunsService, :aggregate_failures, feature_category: :mlops do
  let_it_be(:project) { create(:project) }
  let_it_be(:other_candidate) do
    create(:ml_candidates, :with_metrics_and_params, :with_generic_package, project: project).tap do |candidate|
      create(:package_file, package: candidate.package)
    end
  end

  let!(:candidates) do
    create_list(:ml_candidates, 3, :with_metrics_and_params, :with_metadata, project: project)
  end

  let(:max_rows) { nil }
  let(:runtime_limiter) { Gitlab::Metrics::RuntimeLimiter.new(1.minute) }
  let(:service) do
    described_class.new(Ml::Candidate.id_in(candidates), runtime_limiter: runtime_limiter, max_rows: max_rows)
  end

  before do
    stub_const("#{described_class}::BATCH_PAUSE", 0)
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    it 'deletes the runs and their metrics, params and metadata' do
      candidate_ids = candidates.map(&:id)

      expect(execute.payload).to eq(completed: true)

      expect(Ml::Candidate.where(id: candidate_ids)).to be_empty
      expect(Ml::CandidateMetric.where(candidate_id: candidate_ids)).to be_empty
      expect(Ml::CandidateParam.where(candidate_id: candidate_ids)).to be_empty
      expect(Ml::CandidateMetadata.where(candidate_id: candidate_ids)).to be_empty
      expect(other_candidate.reload.metrics.count).to eq(2)
      expect(service.deleted_rows).to eq(21)
    end

    it 'deletes the latest metrics in sub-batches before the metrics, and keeps those of other runs' do
      candidates.each { |candidate| create(:ml_candidate_latest_metrics, metric: candidate.metrics.first) }
      other_row = create(:ml_candidate_latest_metrics, metric: other_candidate.metrics.first)
      stub_const("#{described_class}::RUN_CHILDREN_SUB_BATCH_SIZES",
        described_class::RUN_CHILDREN_SUB_BATCH_SIZES.merge(Ml::CandidateLatestMetric => 2))

      recorder = ActiveRecord::QueryRecorder.new { execute }
      latest_metric_deletes = recorder.log.grep(/\ADELETE FROM "ml_candidate_latest_metrics"/)

      expect(latest_metric_deletes.size).to eq(2)
      expect(latest_metric_deletes).to all(include('LIMIT 2'))
      expect(recorder.log.index { |q| q.start_with?('DELETE FROM "ml_candidate_latest_metrics"') })
        .to be < recorder.log.index { |q| q.start_with?('DELETE FROM "ml_candidate_metrics"') }
      expect(Ml::CandidateLatestMetric.where(candidate_id: candidates.map(&:id))).to be_empty
      expect(other_row.reload).to be_present
    end

    it 'deletes the metrics, params and metadata in sub-batches of their own size before the runs' do
      stub_const("#{described_class}::RUN_CHILDREN_SUB_BATCH_SIZES",
        { Ml::CandidateMetric => 4, Ml::CandidateParam => 4, Ml::CandidateMetadata => 5 })

      recorder = ActiveRecord::QueryRecorder.new { execute }
      metric_and_param_deletes = recorder.log.grep(/\ADELETE FROM "ml_candidate_(metrics|params)"/)
      metadata_deletes = recorder.log.grep(/\ADELETE FROM "ml_candidate_metadata"/)

      # 6 rows per table: two statements per table
      expect(metric_and_param_deletes.size).to eq(4)
      expect(metric_and_param_deletes).to all(include('LIMIT 4'))
      expect(metadata_deletes.size).to eq(2)
      expect(metadata_deletes).to all(include('LIMIT 5'))
      expect(recorder.log.index { |q| q.start_with?('DELETE FROM "ml_candidate_metadata"') })
        .to be < recorder.log.index { |q| q.start_with?('DELETE FROM "ml_candidates"') }
    end

    context 'when a run of the batch has a model version' do
      let(:promoted_run) do
        create(:ml_model_versions, model: create(:ml_models, project: project)).candidate.tap do |run|
          run.update!(package: create(:generic_package, project: project))
        end
      end

      let(:service) do
        described_class.new(Ml::Candidate.id_in(candidates + [promoted_run]), runtime_limiter: runtime_limiter)
      end

      it 'keeps the run and its package' do
        execute

        expect(Ml::Candidate.id_in(candidates)).to be_empty
        expect(promoted_run.reload).to be_present
        expect(promoted_run.package.reload).to be_default
      end
    end

    context 'when the runs have artifact packages' do
      let!(:candidates) do
        create_list(:ml_candidates, 3, :with_generic_package, project: project).each do |candidate|
          create_list(:package_file, 2, package: candidate.package)
        end
      end

      let(:packages) { Packages::Package.id_in(candidates.map(&:package_id)) }
      let(:package_files) { Packages::PackageFile.for_package_ids(candidates.map(&:package_id)) }

      it 'marks the packages and their files for destruction without a job per package' do
        expect(Packages::MarkPackageFilesForDestructionWorker).not_to receive(:bulk_perform_async_with_contexts)

        execute

        expect(packages.map(&:status)).to all(eq('pending_destruction'))
        expect(package_files.map(&:status)).to all(eq('pending_destruction'))
        expect(other_candidate.package.reload).to be_default
        expect(other_candidate.package.package_files.map(&:status)).to eq(['default'])
      end

      it 'marks the files of every status that is not pending destruction' do
        package_files.first.update!(status: :processing)
        package_files.last.update!(status: :error)

        execute

        expect(package_files.map(&:status)).to all(eq('pending_destruction'))
      end

      it 'deletes the runs in batches, then marks their packages and the package files in sub-batches' do
        stub_const("#{described_class}::RUN_BATCH_SIZE", 2)
        stub_const("#{described_class}::PACKAGE_FILE_SUB_BATCH_SIZE", 1)

        recorder = ActiveRecord::QueryRecorder.new { execute }
        run_deletes = recorder.log.each_index.select { |i| recorder.log[i].start_with?('DELETE FROM "ml_candidates"') }
        package_updates = recorder.log.each_index.select do |i|
          recorder.log[i].start_with?('UPDATE "packages_packages"')
        end

        # 3 packages with 2 files each, batched per package
        expect(recorder.log.grep(/\AUPDATE "packages_package_files"/).size).to eq(6)
        expect(run_deletes.size).to eq(2)
        expect(package_updates.size).to eq(2)
        expect(run_deletes.zip(package_updates)).to all(satisfy { |delete, update| delete < update })
      end

      context 'when a run is updated while its batch is deleted' do
        let(:updated_run) { candidates.first }
        let(:service) do
          described_class.new(Ml::Candidate.id_in(candidates).where(updated_at: ...1.day.ago),
            runtime_limiter: runtime_limiter)
        end

        before do
          Ml::Candidate.id_in(candidates).update_all(updated_at: 2.days.ago)
          allow(Ml::CandidateMetadata).to receive(:for_candidates).and_wrap_original do |original, *args|
            updated_run.touch
            original.call(*args)
          end
        end

        it 'keeps the run and its package files' do
          execute

          expect(Ml::Candidate.id_in(candidates)).to contain_exactly(updated_run)
          expect(updated_run.package.reload).to be_default
          expect(updated_run.package.package_files.map(&:status)).to all(eq('default'))
          expect(package_files.pending_destruction.count).to eq(4)
        end
      end

      it 'marks the packages in the run delete transaction, so a failed marking keeps the runs' do
        allow(Packages::Package).to receive(:id_in).and_raise(ActiveRecord::QueryCanceled)

        expect { execute }.to raise_error(ActiveRecord::QueryCanceled)

        expect(Ml::Candidate.id_in(candidates).count).to eq(3)
      end

      it 'counts the marked files and packages' do
        execute

        expect(service.marked_rows).to eq(9)
      end

      it 'pauses after every file statement' do
        stub_const("#{described_class}::PACKAGE_FILE_SUB_BATCH_SIZE", 3)
        allow(service).to receive(:sleep)

        execute

        # One file statement per package, plus one statement per child table
        expect(service).to have_received(:sleep).with(0).exactly(7).times
      end

      it 'writes no package row again when a repeated batch finds them pending destruction' do
        packages.update_all(status: :pending_destruction)
        package_files.update_all(status: :pending_destruction)

        execute

        expect(service.marked_rows).to eq(0)
        expect(Ml::Candidate.id_in(candidates)).to be_empty
      end

      it 'skips the package and the files that are already pending destruction' do
        marked_package = candidates.first.package
        marked_package.update!(status: :pending_destruction)
        marked_package.package_files.first.update!(status: :pending_destruction)

        recorder = ActiveRecord::QueryRecorder.new { execute }

        expect(service.marked_rows).to eq(7)
        expect(recorder.log.grep(/\AUPDATE "packages_packages"/)).to all(include('"status" != 4'))
        expect(recorder.log.grep(/\AUPDATE "packages_package_files"/)).to all(include('"status" = 0'))
      end

      context 'when the marking reaches max_marked_rows' do
        let(:service) do
          described_class.new(Ml::Candidate.id_in(candidates), runtime_limiter: runtime_limiter, max_marked_rows: 2)
        end

        before do
          stub_const("#{described_class}::PACKAGE_FILE_SUB_BATCH_SIZE", 1)
        end

        it 'marks every file of the deleted runs, then stops and keeps the other runs' do
          stub_const("#{described_class}::RUN_BATCH_SIZE", 1)

          expect(execute.payload).to eq(completed: false)
          expect(Ml::Candidate.id_in(candidates).count).to eq(2)
          expect(package_files.pending_destruction.count).to eq(2)
          expect(service.marked_rows).to eq(3)
        end
      end

      context 'when the marking runs out of time' do
        before do
          stub_const("#{described_class}::RUN_BATCH_SIZE", 1)
          stub_const("#{described_class}::PACKAGE_FILE_SUB_BATCH_SIZE", 1)
          allow(runtime_limiter).to receive(:over_time?) { Packages::PackageFile.pending_destruction.exists? }
        end

        it 'marks every file of the deleted runs, then stops and keeps the other runs' do
          expect(execute.payload).to eq(completed: false)
          expect(Ml::Candidate.id_in(candidates).count).to eq(2)
          expect(package_files.pending_destruction.count).to eq(2)
        end
      end
    end

    context 'when a run has an ml_model package' do
      let!(:candidates) { create_list(:ml_candidates, 2, :with_artifact, project: project) }
      let(:packages) { Packages::Package.id_in(candidates.map(&:package_id)) }

      before do
        create(:package_file, package: candidates.last.package)
      end

      it 'marks the package before its files and destroys the package that has no files' do
        recorder = ActiveRecord::QueryRecorder.new { execute }

        expect(recorder.log.index { |q| q.start_with?('UPDATE "packages_packages"') })
          .to be < recorder.log.index { |q| q.start_with?('UPDATE "packages_package_files"') }
        expect(packages.map(&:id)).to contain_exactly(candidates.last.package_id)
        expect(packages.first).to be_pending_destruction
      end
    end

    context 'when the deletion reaches max_rows' do
      let(:max_rows) { 2 }

      before do
        stub_const("#{described_class}::RUN_CHILDREN_SUB_BATCH_SIZES",
          described_class::RUN_CHILDREN_SUB_BATCH_SIZES.transform_values { 1 })
      end

      it 'stops and keeps the runs' do
        expect { execute }.to change { Ml::CandidateMetric.where(candidate: candidates).count }.from(6).to(4)

        expect(execute.payload).to eq(completed: false)
        expect(Ml::Candidate.id_in(candidates).count).to eq(3)
      end
    end

    context 'when the deletion runs out of time while deleting the children' do
      before do
        stub_const("#{described_class}::RUN_CHILDREN_SUB_BATCH_SIZES",
          described_class::RUN_CHILDREN_SUB_BATCH_SIZES.transform_values { 1 })
        candidates.each { |candidate| create(:ml_candidate_latest_metrics, metric: candidate.metrics.first) }
        allow(runtime_limiter).to receive(:over_time?) do
          Ml::CandidateLatestMetric.where(candidate: candidates).count < 3
        end
      end

      it 'stops after one statement and keeps the runs' do
        expect { execute }.to change { Ml::CandidateLatestMetric.where(candidate: candidates).count }.from(3).to(2)
          .and not_change { Ml::CandidateMetric.where(candidate: candidates).count }

        expect(execute.payload).to eq(completed: false)
        expect(Ml::Candidate.id_in(candidates).count).to eq(3)
      end
    end
  end
end
