# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::StoreScansService, feature_category: :vulnerability_management do
  let_it_be_with_reload(:project) { create(:project, :small_repo) }
  let_it_be(:user) { create(:user) }
  let_it_be(:pipeline) { create(:ci_pipeline, user: user, project: project) }

  describe '.execute' do
    let(:mock_service_object) { instance_double(described_class, execute: true) }

    subject(:execute) { described_class.execute(pipeline) }

    before do
      allow(described_class).to receive(:new).with(pipeline, lease_owner: nil).and_return(mock_service_object)
    end

    it 'delegates the call to an instance of `Security::StoreScansService`' do
      execute

      expect(described_class).to have_received(:new).with(pipeline, lease_owner: nil)
      expect(mock_service_object).to have_received(:execute)
    end
  end

  shared_examples 'does not schedule security reports' do
    it 'does not schedule the `StoreSecurityReportsByProjectWorker`' do
      store_group_of_artifacts

      expect(Security::StoreSecurityReportsByProjectWorker).not_to have_received(:perform_async)
    end
  end

  shared_examples 'does not schedule secret detection' do
    it 'does not schedule ScanSecurityReportSecretsWorker' do
      store_group_of_artifacts

      expect(ScanSecurityReportSecretsWorker).not_to have_received(:perform_async)
    end
  end

  shared_examples 'does not publish Security::ReportsIngestedEvent' do
    it 'does not publish Security::ReportsIngestedEvent' do
      expect(::Gitlab::EventStore).not_to receive(:publish).with(
        an_instance_of(Security::ReportsIngestedEvent)
      )

      store_group_of_artifacts
    end
  end

  shared_examples 'does not schedule token verification' do
    it 'does not schedule GitlabTokenVerificationWorker' do
      store_group_of_artifacts

      expect(Security::SecretDetection::GitlabTokenVerificationWorker).not_to have_received(:perform_async)
    end
  end

  describe '#execute' do
    let(:service_object) { described_class.new(pipeline) }

    let_it_be(:sast_build) { create(:ee_ci_build, pipeline: pipeline, project: project) }
    let_it_be(:dast_build) { create(:ee_ci_build, pipeline: pipeline, project: project) }
    let_it_be(:sast_artifact) { create(:ee_ci_job_artifact, :sast, job: sast_build, project: project) }
    let_it_be(:dast_artifact) { create(:ee_ci_job_artifact, :dast, job: dast_build, project: project) }

    subject(:store_group_of_artifacts) { service_object.execute }

    before do
      allow(Security::StoreSecurityReportsByProjectWorker).to receive(:perform_async)
      allow(ScanSecurityReportSecretsWorker).to receive(:perform_async)
      allow(Security::StoreGroupedScansService).to receive(:execute).and_return(true)
      allow(Security::StoreGroupedSbomScansService).to receive(:execute).and_return(true)
      allow(Security::SecretDetection::GitlabTokenVerificationWorker).to receive(:perform_async)
      stub_licensed_features(sast: true, dast: true, dependency_scanning: true)
    end

    context 'when the pipeline already has a purged security scan' do
      before do
        create(:security_scan, status: :purged, build: sast_build)
      end

      it 'does not store the security scans' do
        store_group_of_artifacts

        expect(Security::StoreGroupedScansService).not_to have_received(:execute)
      end
    end

    it 'stores scans using the proper service' do
      store_group_of_artifacts

      expect(Security::StoreGroupedScansService).to have_received(:execute)
        .with([sast_artifact], pipeline, 'sast', lease_owner: nil)
      expect(Security::StoreGroupedScansService).to have_received(:execute)
        .with([dast_artifact], pipeline, 'dast', lease_owner: nil)
    end

    context 'with a lease owner' do
      let(:service_object) { described_class.new(pipeline, lease_owner: 'job-id') }

      it 'passes the lease owner to the grouped scan service' do
        store_group_of_artifacts

        expect(Security::StoreGroupedScansService).to have_received(:execute)
          .with([sast_artifact], pipeline, 'sast', lease_owner: 'job-id')
      end
    end

    describe 'recording the agentic analyzer scan marker' do
      before do
        allow(Security::AgenticAnalyzer).to receive(:record_scan)
      end

      it 'records the marker when the pipeline has a SAST report' do
        store_group_of_artifacts

        expect(Security::AgenticAnalyzer).to have_received(:record_scan).with(pipeline)
      end

      context 'when the pipeline has no SAST report' do
        let_it_be(:dast_only_pipeline) { create(:ci_pipeline, user: user, project: project) }
        let_it_be(:dast_only_build) { create(:ee_ci_build, pipeline: dast_only_pipeline, project: project) }
        let_it_be(:dast_only_artifact) do
          create(:ee_ci_job_artifact, :dast, job: dast_only_build, project: project)
        end

        let(:service_object) { described_class.new(dast_only_pipeline) }

        it 'does not record the marker' do
          store_group_of_artifacts

          expect(Security::AgenticAnalyzer).not_to have_received(:record_scan)
        end
      end
    end

    context 'when the scans are actually stored' do
      before do
        allow(Security::StoreGroupedScansService).to receive(:execute).and_call_original

        another_sast_build = create(:ee_ci_build, pipeline: pipeline, project: project)
        create(:ee_ci_job_artifact, :sast, job: another_sast_build, project: project)
      end

      it 'resolves the pipeline and project of the artifacts once for the whole batch' do
        expect { store_group_of_artifacts }.to match_query_count(1).for_query(/FROM "p_ci_pipelines"/)
                                           .and match_query_count(1).for_query(/FROM find_projects_by_id/)
                                           .and match_query_count(1).for_query(/FROM "p_ci_build_sources"/)
      end
    end

    describe 'ensuring the default tracked context exists' do
      let_it_be(:default_pipeline) do
        create(:ci_pipeline, project: project, ref: project.default_branch)
      end

      let_it_be(:default_sast_build) do
        create(:ee_ci_build, pipeline: default_pipeline, project: project)
      end

      let_it_be(:default_sast_artifact) do
        create(:ee_ci_job_artifact, :sast, job: default_sast_build, project: project)
      end

      let(:service_object) { described_class.new(default_pipeline) }

      where(vac_enabled: [true, false])

      with_them do
        before do
          stub_feature_flags(vulnerabilities_across_contexts: vac_enabled)
        end

        context 'when no default tracked context exists' do
          it 'creates the default tracked context before storing scans' do
            expect { store_group_of_artifacts }
              .to change { Security::ProjectTrackedContext.for_pipeline(default_pipeline).tracked.count }
              .from(0).to(1)
          end

          it 'creates the context as a context-aware (v2) default branch context' do
            store_group_of_artifacts

            context = Security::ProjectTrackedContext.for_pipeline(default_pipeline).tracked.first
            expect(context).to have_attributes(
              is_default: true,
              uuid_version: Security::ProjectTrackedContext::CONTEXT_AWARE_UUID_VERSION
            )
          end

          it 'has the v2 default context resolvable before the store phase runs' do
            # The whole point of the fix: the context must exist (and be context-aware) by the
            # time findings are stored, so the store phase computes v2 UUIDs that match what
            # ingestion later computes. Assert the context is resolved v2 at the moment
            # StoreGroupedScansService is invoked, not merely that a row exists afterwards.
            resolved_at_store_time = nil
            allow(Security::StoreGroupedScansService).to receive(:execute) do
              resolved_at_store_time = Security::ProjectTrackedContext.for_pipeline(default_pipeline).tracked.first
              true
            end

            store_group_of_artifacts

            expect(resolved_at_store_time).to be_present
            expect(resolved_at_store_time.uuid_version)
              .to eq(Security::ProjectTrackedContext::CONTEXT_AWARE_UUID_VERSION)
            expect(resolved_at_store_time).to be_context_aware_uuids_enabled
          end
        end

        context 'when the tracked context cannot be created' do
          before do
            allow(Security::ProjectTrackedContexts::FindOrCreateService)
              .to receive(:from_pipeline).and_return(
                instance_double(
                  Security::ProjectTrackedContexts::FindOrCreateService,
                  execute!: ServiceResponse.error(message: 'boom')
                )
              )
          end

          it 'logs a warning and does not abort the store phase' do
            expect(Gitlab::AppJsonLogger).to receive(:warn).with(
              hash_including(
                message: 'Failed to ensure default tracked context before storing scans',
                error_message: 'boom',
                project_id: project.id,
                pipeline_id: default_pipeline.id
              )
            )

            expect { store_group_of_artifacts }.not_to raise_error
            expect(Security::StoreGroupedScansService).to have_received(:execute)
          end
        end

        context 'when a default tracked context already exists' do
          before do
            create(:security_project_tracked_context, :tracked,
              project: project, context_name: default_pipeline.ref, is_default: true)
          end

          it 'does not create another one' do
            expect(Security::ProjectTrackedContexts::FindOrCreateService).not_to receive(:from_pipeline)

            expect { store_group_of_artifacts }
              .not_to change { Security::ProjectTrackedContext.for_pipeline(default_pipeline).tracked.count }
          end
        end

        context 'when another transaction is creating the default context' do
          before do
            service = instance_double(Security::ProjectTrackedContexts::FindOrCreateService)
            allow(service).to receive(:execute!).and_raise(Security::ProjectTrackedContexts::BusyError, 'Please retry')
            allow(Security::ProjectTrackedContexts::FindOrCreateService).to receive(:from_pipeline).and_return(service)
          end

          it 'retries before storing scans or scheduling ingestion', :aggregate_failures do
            expect { store_group_of_artifacts }.to raise_error(Security::ProjectTrackedContexts::BusyError)

            expect(Security::StoreGroupedScansService).not_to have_received(:execute)
            expect(Security::StoreGroupedSbomScansService).not_to have_received(:execute)
            expect(Security::StoreSecurityReportsByProjectWorker).not_to have_received(:perform_async)
          end
        end

        context 'when the pipeline is not on the default branch' do
          let_it_be(:feature_pipeline) do
            create(:ci_pipeline, project: project, ref: 'feature-branch')
          end

          let(:service_object) { described_class.new(feature_pipeline) }

          it 'does not create a default tracked context' do
            expect(Security::ProjectTrackedContexts::FindOrCreateService).not_to receive(:from_pipeline)

            store_group_of_artifacts
          end
        end
      end
    end

    context 'when license feature is not available' do
      before do
        stub_licensed_features(sast: false, dast: false, dependency_scanning: false)
      end

      it 'does not store scans' do
        store_group_of_artifacts

        expect(Security::StoreGroupedScansService).not_to have_received(:execute)
          .with([sast_artifact], pipeline, 'sast', lease_owner: nil)
        expect(Security::StoreGroupedScansService).not_to have_received(:execute)
          .with([dast_artifact], pipeline, 'dast', lease_owner: nil)
      end
    end

    context 'when there is a dependency scanning SBoM' do
      let_it_be(:cyclonedx_build) { create(:ee_ci_build, :success, pipeline: pipeline, project: project) }
      let_it_be(:cyclonedx_artifact) { create(:ee_ci_job_artifact, :cyclonedx, job: cyclonedx_build) }

      it 'stores the sbom scans' do
        store_group_of_artifacts

        expect(Security::StoreGroupedSbomScansService).to have_received(:execute)
          .with([cyclonedx_artifact], pipeline, 'dependency_scanning', lease_owner: nil)
      end
    end

    context 'with cyclonedx from a container scanning job' do
      let_it_be(:cyclonedx_cs_build) { create(:ee_ci_build, pipeline: pipeline) }
      let_it_be(:cyclonedx_cs_artifact) do
        create(:ee_ci_job_artifact, :cyclonedx_container_scanning, job: cyclonedx_cs_build)
      end

      it 'does not execute container scanning cyclonedx artifact' do
        store_group_of_artifacts

        expect(Security::StoreGroupedSbomScansService).not_to have_received(:execute)
          .with([cyclonedx_cs_artifact], pipeline, 'container_scanning', lease_owner: nil)
      end
    end

    describe 'storing security reports' do
      context 'when the pipeline is for the default branch' do
        let(:project_id) { pipeline.project.id }
        let(:cache_key) { Security::StoreSecurityReportsByProjectWorker.cache_key(project_id: project_id) }

        before do
          allow(pipeline).to receive(:default_branch?).and_return(true)
        end

        it 'schedules the `StoreSecurityReportsByProjectWorker`' do
          store_group_of_artifacts

          expect(Security::StoreSecurityReportsByProjectWorker).to have_received(:perform_async).with(
            project_id
          )
        end

        it 'sets the expected redis cache value', :clean_gitlab_redis_shared_state do
          expect { store_group_of_artifacts }.to change {
            Gitlab::Redis::SharedState.with { |redis| redis.get(cache_key) }
          }.from(nil).to(start_with("#{pipeline.id}:"))
        end
      end

      context 'when the pipeline is not for the default branch' do
        before do
          allow(pipeline).to receive(:default_branch?).and_return(false)
        end

        it_behaves_like 'does not schedule security reports'
      end

      context 'when a business logic security scan pipeline and the default-branch pipeline both finish',
        :clean_gitlab_redis_shared_state do
        let_it_be(:agentic_scan_pipeline) { create(:ci_pipeline, project: project, source: :duo_workflow) }

        let(:worker) { Security::StoreSecurityReportsByProjectWorker }
        let(:cache_key) { worker.cache_key(project_id: project.id) }
        let(:agentic_scan_cache_key) { worker.agentic_scan_cache_key(project_id: project.id) }

        before do
          allow(pipeline).to receive(:default_branch?).and_return(true)
          allow(agentic_scan_pipeline).to receive(:default_branch?).and_return(false)
          allow(Security::AgenticAnalyzer).to receive(:default_branch_scan?).and_call_original
          allow(Security::AgenticAnalyzer).to receive(:default_branch_scan?)
            .with(agentic_scan_pipeline).and_return(true)
        end

        def redis_get(key)
          Gitlab::Redis::SharedState.with { |redis| redis.get(key) }
        end

        it 'keeps each pipeline in its own slot, whichever finishes last' do
          described_class.new(pipeline).execute
          described_class.new(agentic_scan_pipeline).execute

          expect(redis_get(cache_key)).to start_with("#{pipeline.id}:")
          expect(redis_get(agentic_scan_cache_key)).to start_with("#{agentic_scan_pipeline.id}:")
          expect(worker).to have_received(:perform_async).with(project.id).twice
        end
      end
    end

    describe 'secret detection scheduling' do
      before do
        pipeline.project.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)

        allow(Gitlab::CurrentSettings).to receive(
          :secret_detection_token_revocation_enabled?).and_return(true)
      end

      context 'when there are no secret detection scans' do
        it_behaves_like 'does not schedule secret detection'
      end

      context 'when there are secret detection scans' do
        let_it_be(:scan) { create(:security_scan, scan_type: :secret_detection, build: sast_build) }
        let_it_be(:finding) do
          create(:security_finding, scan: scan, scanner: create(:vulnerabilities_scanner, project: project))
        end

        it 'schedules secret detection' do
          store_group_of_artifacts

          expect(ScanSecurityReportSecretsWorker).to have_received(:perform_async).with(pipeline.id)
        end

        context 'when project is not public' do
          before do
            pipeline.project.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
          end

          it_behaves_like 'does not schedule secret detection'
        end

        context 'when application setting is disabled' do
          before do
            allow(Gitlab::CurrentSettings).to receive(
              :secret_detection_token_revocation_enabled?).and_return(false)
          end

          it_behaves_like 'does not schedule secret detection'
        end
      end
    end

    describe 'token verification scheduling' do
      before do
        allow(pipeline).to receive(:default_branch?).and_return(false)
        pipeline.project.security_setting.update!(validity_checks_enabled: true)
      end

      context 'when there are no secret detection scans' do
        it_behaves_like 'does not schedule token verification'
      end

      context 'when there are secret detection scans' do
        let_it_be(:scan) { create(:security_scan, scan_type: :secret_detection, build: sast_build) }
        let_it_be(:finding) do
          create(:security_finding, scan: scan, scanner: create(:vulnerabilities_scanner, project: project))
        end

        it 'schedules token verification' do
          store_group_of_artifacts

          expect(Security::SecretDetection::GitlabTokenVerificationWorker).to have_received(:perform_async)
            .with(pipeline.id)
        end

        context 'when pipeline is on the default branch' do
          before do
            allow(pipeline).to receive(:default_branch?).and_return(true)
          end

          it_behaves_like 'does not schedule token verification'
        end

        context 'when validity checks setting is disabled' do
          before do
            pipeline.project.security_setting.update!(validity_checks_enabled: false)
          end

          it_behaves_like 'does not schedule token verification'
        end
      end
    end

    context 'when no scans were stored' do
      before do
        allow(Security::StoreGroupedScansService).to receive(:execute).and_return(false)
        allow(Security::StoreGroupedSbomScansService).to receive(:execute).and_return(false)
      end

      context 'and the pipeline is for the default branch' do
        before do
          allow(pipeline).to receive(:default_branch?).and_return(true)
        end

        it 'still schedules the `StoreSecurityReportsByProjectWorker`' do
          store_group_of_artifacts

          expect(Security::StoreSecurityReportsByProjectWorker).to have_received(:perform_async).with(
            pipeline.project.id
          )
        end
      end

      context 'and secret detection would be scheduled' do
        let_it_be(:scan) { create(:security_scan, scan_type: :secret_detection, build: sast_build) }
        let_it_be(:finding) do
          create(:security_finding, scan: scan, scanner: create(:vulnerabilities_scanner, project: project))
        end

        before do
          pipeline.project.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)
          allow(Gitlab::CurrentSettings).to receive(
            :secret_detection_token_revocation_enabled?).and_return(true)
        end

        it 'still schedules secret detection' do
          store_group_of_artifacts

          expect(ScanSecurityReportSecretsWorker).to have_received(:perform_async).with(pipeline.id)
        end
      end

      context 'and token verification would be scheduled' do
        let_it_be(:scan) { create(:security_scan, scan_type: :secret_detection, build: sast_build) }
        let_it_be(:finding) do
          create(:security_finding, scan: scan, scanner: create(:vulnerabilities_scanner, project: project))
        end

        before do
          allow(pipeline).to receive(:default_branch?).and_return(false)
          pipeline.project.security_setting.update!(validity_checks_enabled: true)
        end

        it 'still schedules token verification' do
          store_group_of_artifacts

          expect(Security::SecretDetection::GitlabTokenVerificationWorker).to have_received(:perform_async)
            .with(pipeline.id)
        end
      end
    end

    context 'with cyclonedx and dependency scanning artifacts related to the same job' do
      let_it_be(:pipeline) { create(:ci_pipeline, ref: project.default_branch, user: user, project: project) }
      let_it_be(:build) { create(:ee_ci_build, :success, pipeline: pipeline, project: project) }
      let_it_be(:cyclonedx_artifact) { create(:ee_ci_job_artifact, :cyclonedx, job: build) }
      let_it_be(:dependency_scanning_artifact) { create(:ee_ci_job_artifact, :dependency_scanning, job: build) }
      let_it_be(:cyclonedx_findings_count) { 1 }
      let_it_be(:ds_findings_count) { 4 }
      let_it_be(:affected_package) do
        create(:pm_affected_package, purl_type: :npm, package_name: 'yargs-parser', affected_range: "<9.1")
      end

      let_it_be(:security_report) { dependency_scanning_artifact.security_report }

      before do
        allow(Security::StoreGroupedScansService).to receive(:execute).and_call_original
        allow(Security::StoreGroupedSbomScansService).to receive(:execute).and_call_original
      end

      it 'skips the cyclonedx artifact and only processes the dependency_scanning artifact' do
        store_group_of_artifacts

        expect(Security::StoreGroupedSbomScansService).not_to have_received(:execute)
          .with([cyclonedx_artifact], pipeline, 'dependency_scanning', lease_owner: nil)
        expect(Security::StoreGroupedScansService).to have_received(:execute)
          .with([dependency_scanning_artifact], pipeline, 'dependency_scanning', lease_owner: nil)
      end

      context 'with different artifacts with findings with similar uuid' do
        before do
          # rubocop:disable RSpec/AnyInstanceOf -- not the next instance
          allow_any_instance_of(EE::Ci::JobArtifact).to receive(:security_report).and_return(security_report)
          # rubocop:enable RSpec/AnyInstanceOf
        end

        it 'does not created cyclonedx related findings' do
          expect { store_group_of_artifacts }.to change { Security::Finding.count }.by(ds_findings_count)
        end
      end
    end

    context 'with different jobs with the same cyclonedx related findings' do
      let_it_be(:build) { create(:ee_ci_build, :success, pipeline: pipeline, project: project) }
      let_it_be(:cyclonedx_artifact) { create(:ee_ci_job_artifact, :cyclonedx, job: build) }
      let_it_be(:cyclonedx_findings_count) { 1 }
      let_it_be(:affected_package) do
        create(:pm_affected_package, purl_type: :npm, package_name: 'yargs-parser', affected_range: "<9.1")
      end

      before do
        allow(Security::StoreGroupedScansService).to receive(:execute).and_call_original
        allow(Security::StoreGroupedSbomScansService).to receive(:execute).and_call_original
      end

      it 'creates only unique security findings' do
        expect { store_group_of_artifacts }.to change {
          Security::Finding.deduplicated.count
        }.by(cyclonedx_findings_count)
      end
    end

    it 'publishes Security::ReportsIngestedEvent' do
      expect(::Gitlab::EventStore).to receive(:publish).with(
        an_instance_of(Security::ReportsIngestedEvent).and(
          having_attributes(data: { pipeline_id: pipeline.id })
        )
      )

      store_group_of_artifacts
    end

    context 'when the pipeline has purged security scans' do
      before do
        create(:security_scan, status: :purged, build: sast_build)
      end

      it_behaves_like 'does not publish Security::ReportsIngestedEvent'
    end

    context 'when storing scans raises an error' do
      before do
        allow(Security::StoreGroupedScansService).to receive(:execute).and_raise(StandardError)
      end

      it 'does not publish Security::ReportsIngestedEvent' do
        expect(::Gitlab::EventStore).not_to receive(:publish).with(
          an_instance_of(Security::ReportsIngestedEvent)
        )

        expect { store_group_of_artifacts }.to raise_error(StandardError)
      end
    end
  end
end
