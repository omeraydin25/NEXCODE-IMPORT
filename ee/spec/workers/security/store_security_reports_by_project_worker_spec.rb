# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::StoreSecurityReportsByProjectWorker, feature_category: :vulnerability_management do
  include_context 'with bl_security enabled for the instance'

  let_it_be(:group)   { create(:group) }
  let_it_be(:project) { create(:project, :pipeline_refs, namespace: group) }
  let_it_be(:tracked_context) do
    create(:security_project_tracked_context, :default, project: project, context_name: project.default_branch)
  end

  let(:pipeline) do
    create(
      :ee_ci_pipeline,
      :with_sast_report,
      status: :success,
      ref: project.default_branch,
      project: project,
      user: project.creator
    )
  end

  let(:scan_object) do
    ::Gitlab::Ci::Reports::Security::Scan.new(
      {
        "type" => :sast,
        "start_time" => "20241022T11:56:41",
        "end_time" => "20241022T11:57:39",
        "status" => "success"
      })
  end

  describe 'deduplication' do
    it 'coalesces concurrent jobs for the same project' do
      expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
      expect(described_class.get_deduplication_options).to include(if_deduplicated: :reschedule_once)
    end
  end

  describe 'concurrency limit' do
    it 'bounds concurrent executions' do
      expect(described_class.get_concurrency_limit).to eq(800)
    end
  end

  describe 'deferring on database health' do
    it 'watches the high-churn vulnerability tables on the sec database' do
      expect(described_class.database_health_check_attrs).to include(
        gitlab_schema: :gitlab_sec,
        tables: %w[
          vulnerability_reads
          vulnerability_occurrences
          vulnerabilities
          vulnerability_identifiers
          security_finding_enrichments
          vulnerability_occurrence_identifiers
        ],
        delay_by: 5.minutes
      )
    end

    it 'defers on database health signals' do
      expect(described_class.defer_on_database_health_signal?).to be(true)
    end
  end

  describe '.cache_key' do
    subject { described_class.cache_key(project_id: project.id) }

    it { is_expected.to eq("#{described_class}::latest_pipeline_with_security_reports::#{project.id}") }

    context 'when project_id is nil' do
      it 'returns nil' do
        expect(described_class.cache_key(project_id: nil)).to be_nil
      end
    end

    context 'when project_id is not present' do
      it 'returns nil' do
        expect(described_class.cache_key(project_id: '')).to be_nil
      end
    end
  end

  describe '.agentic_scan_cache_key' do
    it 'is separate from the regular slot' do
      key = described_class.agentic_scan_cache_key(project_id: project.id)

      expect(key).to eq("#{described_class}::latest_agentic_scan_pipeline::#{project.id}")
      expect(key).not_to eq(described_class.cache_key(project_id: project.id))
    end

    it 'returns nil without a project_id' do
      expect(described_class.agentic_scan_cache_key(project_id: nil)).to be_nil
    end
  end

  describe '#perform with a business logic security scan pipeline', :clean_gitlab_redis_shared_state do
    let(:worker) { described_class.new }
    let(:agentic_scan_pipeline) do
      create(:ee_ci_pipeline, :duo_workflow_workload, project: project, ref: 'refs/workloads/abc123')
    end

    let(:agentic_scan_cache_key) { described_class.agentic_scan_cache_key(project_id: project.id) }

    before do
      stub_licensed_features(sast: true)
      allow(::Security::Ingestion::IngestReportsService).to receive(:execute)
      # The project has no repository, so the default-branch SHA check is covered in AgenticAnalyzer's spec.
      allow(::Security::AgenticAnalyzer).to receive(:default_branch_scan?).and_return(true)
      Gitlab::Redis::SharedState.with do |redis|
        described_class.store_agentic_scan_pipeline(redis, agentic_scan_pipeline)
      end
    end

    def agentic_scan_slot
      Gitlab::Redis::SharedState.with { |redis| redis.get(agentic_scan_cache_key) }
    end

    def regular_slot
      Gitlab::Redis::SharedState.with { |redis| redis.get(described_class.cache_key(project_id: project.id)) }
    end

    it 'expires the slot so a scan that is never ingested does not linger' do
      ttl = Gitlab::Redis::SharedState.with { |redis| redis.ttl(agentic_scan_cache_key) }

      expect(ttl).to be_between(1, described_class::AGENTIC_SCAN_SLOT_TTL.to_i)
    end

    context 'when the regular pipeline finished too' do
      before do
        update_cache(pipeline)
      end

      it 'ingests both pipelines, the regular one first, and frees the scan slot' do
        worker.perform(project.id)

        expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).with(pipeline).ordered
        expect(::Security::Ingestion::IngestReportsService)
          .to have_received(:execute).with(agentic_scan_pipeline).ordered
        expect(agentic_scan_slot).to be_nil
      end

      it 'frees the regular slot so the next run does not ingest that pipeline again' do
        2.times { worker.perform(project.id) }

        expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).once.with(pipeline)
        expect(regular_slot).to be_nil
      end

      context 'when a newer regular pipeline takes the slot during ingestion' do
        let(:newer_pipeline) { create(:ee_ci_pipeline, project: project, ref: project.default_branch) }

        before do
          allow(::Security::Ingestion::IngestReportsService).to receive(:execute).with(pipeline) do
            update_cache(newer_pipeline)
          end
        end

        it 'keeps the newer pipeline for the next run' do
          worker.perform(project.id)

          expect(regular_slot).to start_with("#{newer_pipeline.id}:")
        end
      end

      context 'when the slot holds a bare pipeline ID written before the deploy' do
        before do
          Gitlab::Redis::SharedState.with do |redis|
            redis.set(described_class.cache_key(project_id: project.id), pipeline.id)
          end
        end

        it 'ingests the pipeline and frees the slot' do
          worker.perform(project.id)

          expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).with(pipeline)
          expect(regular_slot).to be_nil
        end
      end

      context 'when the same pipeline is stored again during ingestion' do
        before do
          # A retried security job completes the pipeline again while it is being ingested.
          allow(::Security::Ingestion::IngestReportsService).to receive(:execute).with(pipeline) do
            Gitlab::Redis::SharedState.with do |redis|
              redis.set(described_class.cache_key(project_id: project.id), described_class.slot_value(pipeline))
            end
          end
        end

        it 'keeps the new write for the next run' do
          worker.perform(project.id)

          expect(regular_slot).to start_with("#{pipeline.id}:")
        end
      end

      context 'when ingesting the scan pipeline fails' do
        before do
          allow(::Security::Ingestion::IngestReportsService).to receive(:execute).with(agentic_scan_pipeline)
            .and_raise(ActiveRecord::QueryCanceled)
        end

        it 'still ingests the regular pipeline and keeps the scan for the retry' do
          expect { worker.perform(project.id) }.to raise_error(ActiveRecord::QueryCanceled)

          expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).with(pipeline)
          expect(regular_slot).to be_nil
          expect(agentic_scan_slot).to start_with("#{agentic_scan_pipeline.id}:")
        end
      end

      context 'when agentic analyzer ingestion is disabled' do
        let(:bl_security_enabled_for_instance) { false }

        before do
          stub_feature_flags(agentic_analyzer_security_ingestion: false, skillguard_analyzer: false)
        end

        it 'ingests only the regular pipeline, as before' do
          worker.perform(project.id)

          expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).once.with(pipeline)
          expect(agentic_scan_slot).to start_with("#{agentic_scan_pipeline.id}:")
          expect(regular_slot).to start_with("#{pipeline.id}:")
        end

        context 'when the SkillGuard flow is on' do
          before do
            stub_feature_flags(skillguard_analyzer: true)
          end

          it 'skips the business logic scan pipeline and keeps it for when its flow is back on',
            :aggregate_failures do
            worker.perform(project.id)

            expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).once.with(pipeline)
            expect(agentic_scan_slot).to start_with("#{agentic_scan_pipeline.id}:")
          end
        end
      end

      context 'when the slot holds a SkillGuard scan and only the business logic flow is on' do
        let(:agentic_scan_pipeline) do
          create(:ee_ci_pipeline, :duo_workflow_workload, project: project, ref: 'refs/workloads/abc123',
            workflow_definition: ::Ai::Catalog::FoundationalFlow::SkillguardScan::Definition::REFERENCE)
        end

        before do
          stub_feature_flags(skillguard_analyzer: false)
        end

        it 'skips the SkillGuard scan pipeline and keeps it for when its flow is back on', :aggregate_failures do
          worker.perform(project.id)

          expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).once.with(pipeline)
          expect(agentic_scan_slot).to start_with("#{agentic_scan_pipeline.id}:")
        end
      end
    end

    context 'when only the scan pipeline finished' do
      it 'ingests it' do
        worker.perform(project.id)

        expect(::Security::Ingestion::IngestReportsService).to have_received(:execute).once.with(agentic_scan_pipeline)
      end
    end

    context 'when the scan pipeline is no longer a default-branch scan' do
      before do
        allow(::Security::AgenticAnalyzer).to receive(:default_branch_scan?).and_return(false)
      end

      it 'frees the slot without ingesting' do
        worker.perform(project.id)

        expect(::Security::Ingestion::IngestReportsService).not_to have_received(:execute)
        expect(agentic_scan_slot).to be_nil
      end
    end

    context 'when a newer scan pipeline takes the slot during ingestion' do
      let(:newer_agentic_scan_pipeline) do
        create(:ee_ci_pipeline, :duo_workflow_workload, project: project, ref: 'refs/workloads/def456')
      end

      before do
        allow(::Security::Ingestion::IngestReportsService).to receive(:execute).with(agentic_scan_pipeline) do
          Gitlab::Redis::SharedState.with do |redis|
            described_class.store_agentic_scan_pipeline(redis, newer_agentic_scan_pipeline)
          end
        end
      end

      it 'keeps the newer pipeline for the next run' do
        worker.perform(project.id)

        expect(agentic_scan_slot).to start_with("#{newer_agentic_scan_pipeline.id}:")
      end
    end

    context 'when the same scan pipeline is stored again during ingestion' do
      before do
        allow(::Security::Ingestion::IngestReportsService).to receive(:execute).with(agentic_scan_pipeline) do
          Gitlab::Redis::SharedState.with do |redis|
            described_class.store_agentic_scan_pipeline(redis, agentic_scan_pipeline)
          end
        end
      end

      it 'keeps the new write for the next run' do
        worker.perform(project.id)

        expect(agentic_scan_slot).to start_with("#{agentic_scan_pipeline.id}:")
      end
    end

    context 'when the scan pipeline was deleted' do
      before do
        Gitlab::Redis::SharedState.with { |redis| redis.set(agentic_scan_cache_key, non_existing_record_id) }
      end

      it 'frees the slot without ingesting' do
        worker.perform(project.id)

        expect(::Security::Ingestion::IngestReportsService).not_to have_received(:execute)
        expect(agentic_scan_slot).to be_nil
      end
    end
  end

  describe '#perform' do
    subject(:perform) { worker.perform(project_id) }

    let(:worker) { described_class.new }

    context 'when there is no project with the given ID' do
      let(:project_id) { non_existing_record_id }

      it 'does not raise an error' do
        expect { perform }.not_to raise_error
      end
    end

    context 'when there is no pipeline associated to the project' do
      let(:project_id) { project.id }

      before do
        stub_licensed_features(sast: true)
      end

      it 'does not raise an error' do
        expect { perform }.not_to raise_error
      end
    end

    context "when the security reports feature is not available" do
      where(report_type: Enums::Ci::JobArtifact.security_report_file_types.map(&:to_sym))
      with_them do
        before do
          stub_licensed_features(report_type => false)
        end

        it 'does not execute IngestReportsService' do
          expect(::Security::Ingestion::IngestReportsService).not_to receive(:execute)

          worker.perform(project.id)
        end
      end
    end

    context 'when at least one security report feature is enabled' do
      where(report_type: Enums::Ci::JobArtifact.security_report_file_types.map(&:to_sym))

      with_them do
        before do
          stub_licensed_features(report_type => true)
          update_cache(pipeline)
        end

        it 'executes IngestReportsService for given pipeline' do
          expect(::Security::Ingestion::IngestReportsService).to receive(:execute).with(pipeline)

          worker.perform(project.id)
        end
      end
    end

    context 'when running SAST analyzers that produce duplicate vulnerabilities' do
      let(:pipeline2) do
        create(
          :ee_ci_pipeline,
          :with_sast_report,
          status: :success,
          ref: 'master',
          project: project,
          user: project.creator,
          pipeline_metadata: create(:ci_pipeline_metadata, project: project)
        )
      end

      where(vulnerability_finding_signatures_enabled: [true, false])
      with_them do
        before do
          stub_licensed_features(
            sast: true,
            vulnerability_finding_signatures: vulnerability_finding_signatures_enabled
          )
          update_cache(pipeline)
        end

        context 'and prefers original analyzer over semgrep when deduplicating' do
          let(:artifact_bandit1) do
            create(
              :ci_build, :sast, :success,
              user: project.creator, pipeline: pipeline, project: project
            ).then { |build| create(:ee_ci_job_artifact, :sast_bandit, job: build) }
          end

          let(:artifact_bandit2) do
            create(
              :ci_build, :sast, :success,
              user: project.creator, pipeline: pipeline2, project: project
            ).then { |build| create(:ee_ci_job_artifact, :sast_bandit, job: build) }
          end

          let(:artifact_semgrep) do
            create(
              :ci_build, :sast, :success,
              user: project.creator, pipeline: pipeline2, project: project
            ).then { |build| create(:ee_ci_job_artifact, :sast_semgrep_for_bandit, job: build) }
          end

          it 'does not duplicate vulnerabilities' do
            # seeding a scan that should be ingested as a vulnerability
            allow(artifact_bandit1.security_report).to receive(:scan).and_return(scan_object)
            Security::StoreGroupedScansService.execute([artifact_bandit1], pipeline, 'sast')
            expect(Security::Finding.count).to eq 1
            expect(Security::Scan.count).to eq 1

            # ingest the security finding/scan into a
            # vulnerability/vulnerability_finding
            expect { worker.perform(project.id) }.to change {
              Vulnerabilities::Finding.count
            }.from(0).to(1).and change { Vulnerability.count }.from(0).to(1)

            # seeding a scan that is indicating the same vulnerability
            # we just ingested
            allow(artifact_bandit2.security_report).to receive(:scan).and_return(scan_object)
            allow(artifact_semgrep.security_report).to receive(:scan).and_return(scan_object)
            Security::StoreGroupedScansService.execute([artifact_bandit2, artifact_semgrep], pipeline2, 'sast')
            expect(Security::Finding.count).to eq 3
            expect(Security::Scan.count).to eq 3

            # simulate a new pipeline completing
            update_cache(pipeline2)

            # After running the worker again, we do not create
            # additional vulnerabiities (since they would be duplicates)
            expect { worker.perform(project.id) }
              .to not_change { Vulnerabilities::Finding.count }
              .and not_change { Vulnerability.count }
          end
        end

        context 'and prefers semgrep over original analyzer when deduplicating' do
          let(:artifact_gosec1) do
            create(
              :ci_build, :sast, :success,
              user: project.creator, pipeline: pipeline, project: project
            ).then { |build| create(:ee_ci_job_artifact, :sast_gosec, job: build) }
          end

          let(:artifact_gosec2) do
            create(
              :ci_build, :sast, :success,
              user: project.creator, pipeline: pipeline2, project: project
            ).then { |build| create(:ee_ci_job_artifact, :sast_gosec, job: build) }
          end

          let(:artifact_semgrep) do
            create(
              :ci_build, :sast, :success,
              user: project.creator, pipeline: pipeline2, project: project
            ).then { |build| create(:ee_ci_job_artifact, :sast_semgrep_for_gosec, job: build) }
          end

          it 'does not duplicate vulnerabilities' do
            # seeding a scan that should be ingested as a vulnerability
            allow(artifact_gosec1.security_report).to receive(:scan).and_return(scan_object)
            Security::StoreGroupedScansService.execute([artifact_gosec1], pipeline, 'sast')
            expect(Security::Finding.count).to eq 1
            expect(Security::Scan.count).to eq 1

            # ingest the security finding/scan into a
            # vulnerability/vulnerability_finding
            expect { worker.perform(project.id) }.to change {
              Vulnerabilities::Finding.count
            }.from(0).to(1).and change { Vulnerability.count }.from(0).to(1)

            # seeding a scan that is indicating the same vulnerability
            # we just ingested
            allow(artifact_gosec2.security_report).to receive(:scan).and_return(scan_object)
            allow(artifact_semgrep.security_report).to receive(:scan).and_return(scan_object)
            Security::StoreGroupedScansService.execute([artifact_gosec2, artifact_semgrep], pipeline2, 'sast')
            expect(Security::Finding.count).to eq 3
            expect(Security::Scan.count).to eq 3

            # simulate a new pipeline completing
            update_cache(pipeline2)

            # After running the worker again, we do not create
            # additional vulnerabiities (since they would be duplicates)
            expect { worker.perform(project.id) }
              .to not_change { Vulnerabilities::Finding.count }
              .and not_change { Vulnerability.count }
          end
        end
      end
    end

    context 'when resolving dropped identifiers', :sidekiq_inline do
      let(:artifact_semgrep1) { create(:ee_ci_job_artifact, :sast_semgrep_for_multiple_findings, job: semgrep1_build) }

      let(:semgrep1_build) do
        create(:ci_build, :sast, :success, user: project.creator, pipeline: pipeline, project: project)
      end

      let(:pipeline2) do
        create(
          :ee_ci_pipeline,
          :with_sast_report,
          status: :success,
          ref: 'master',
          project: project,
          user: project.creator
        )
      end

      let(:artifact_semgrep2) { create(:ee_ci_job_artifact, :sast_semgrep_for_gosec, job: semgrep2_build) }
      let(:semgrep2_build) do
        create(:ci_build, :sast, :success, user: project.creator, pipeline: pipeline2, project: project)
      end

      before do
        stub_licensed_features(sast: true)
        update_cache(pipeline)
      end

      it 'resolves vulnerabilities' do
        allow(artifact_semgrep1.security_report).to receive(:scan).and_return(scan_object)
        allow(::Vulnerabilities::TriggerFalsePositiveDetectionWorkflowWorker).to receive(:perform_async)

        expect do
          Security::StoreGroupedScansService.execute([artifact_semgrep1], pipeline, 'sast')
        end.to change { Security::Finding.count }.by(2)
           .and change { Security::Scan.count }.by(1)

        expect do
          worker.perform(project.id)
        end.to change { Vulnerabilities::Finding.count }.by(2)
           .and change { Vulnerability.count }.by(2)
           .and change { project.vulnerabilities.with_resolution(false).count }.by(2)
           .and change { project.vulnerabilities.with_states(%w[detected]).count }.by(2)

        allow(artifact_semgrep2.security_report).to receive(:scan).and_return(scan_object)
        expect do
          Security::StoreGroupedScansService.execute([artifact_semgrep2], pipeline2, 'sast')
        end.to change { Security::Finding.count }.by(1)
           .and change { Security::Scan.count }.by(1)

        # simulate a new pipeline completing
        update_cache(pipeline2)

        expect do
          worker.perform(project.id)
        end.to not_change { Vulnerabilities::Finding.count }
           .and not_change { Vulnerability.count }
           .and change { project.vulnerabilities.with_resolution(true).count }.by(1)
           .and change { project.vulnerabilities.with_states(%w[detected]).count }.by(-1)
           .and change { project.vulnerabilities.with_states(%w[resolved]).count }.by(1)
      end
    end

    context "when the same scanner runs multiple times in one pipeline" do
      let(:artifact_sast1) do
        create(
          :ci_build, :sast, :success,
          user: project.creator, pipeline: pipeline, project: project
        ).then { |build| create(:ee_ci_job_artifact, :semgrep_web_vulnerabilities, job: build) }
      end

      let(:artifact_sast2) do
        create(
          :ci_build, :sast, :success,
          user: project.creator, pipeline: pipeline, project: project
        ).then { |build| create(:ee_ci_job_artifact, :semgrep_api_vulnerabilities, job: build) }
      end

      before do
        stub_licensed_features(sast: true)
        update_cache(pipeline)
      end

      it "does not mark any of the detected vulnerabilities as resolved",
        :aggregate_failures do
        allow(artifact_sast2.security_report).to receive(:scan).and_return(scan_object)
        Security::StoreGroupedScansService.execute([artifact_sast2], pipeline, 'sast')
        expect(Security::Finding.count).to eq 1
        expect(Security::Scan.count).to eq 1

        allow(artifact_sast1.security_report).to receive(:scan).and_return(scan_object)
        Security::StoreGroupedScansService.execute([artifact_sast1], pipeline, 'sast')
        expect(Security::Finding.count).to eq 2
        expect(Security::Scan.count).to eq 2

        expect { worker.perform(project.id) }.to change { Vulnerability.count }.by(2)
        expect(project.vulnerabilities.map(&:resolved_on_default_branch)).not_to include(true)
      end
    end
  end

  def update_cache(pipeline)
    cache_key = described_class.cache_key(project_id: pipeline.project_id)
    Gitlab::Redis::SharedState.with { |redis| redis.set(cache_key, described_class.slot_value(pipeline)) }
  end
end
