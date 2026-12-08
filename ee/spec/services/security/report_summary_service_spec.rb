# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ReportSummaryService, '#execute',
  :clean_gitlab_redis_rate_limiting, feature_category: :vulnerability_management do
  let_it_be_with_reload(:pipeline) { create(:ci_pipeline, :success) }
  let_it_be(:user) { create(:user) }
  let(:result) do
    described_class.new(
      pipeline,
      selection_information,
      current_user: user
    ).execute
  end

  let_it_be_with_reload(:build_ds) { create(:ci_build, :success, name: 'dependency_scanning', pipeline: pipeline) }
  let_it_be_with_reload(:artifact_ds) { create(:ee_ci_job_artifact, :dependency_scanning, job: build_ds) }
  let_it_be_with_reload(:report_ds) { create(:ci_reports_security_report, type: :dependency_scanning) }
  let_it_be_with_reload(:scan_ds) { create(:security_scan, scan_type: :dependency_scanning, build: build_ds) }

  let_it_be_with_reload(:build_sast) { create(:ci_build, :success, name: 'sast', pipeline: pipeline) }
  let_it_be_with_reload(:artifact_sast) { create(:ee_ci_job_artifact, :sast, job: build_sast) }
  let_it_be_with_reload(:report_sast) { create(:ci_reports_security_report, type: :sast) }
  let_it_be_with_reload(:scan_sast) { create(:security_scan, scan_type: :sast, build: build_sast) }

  let_it_be_with_reload(:build_dast) { create(:ci_build, :success, name: 'dast', pipeline: pipeline) }
  let_it_be_with_reload(:artifact_dast) { create(:ee_ci_job_artifact, :dast_large_scanned_resources_field, job: build_dast) }
  let_it_be_with_reload(:report_dast) { create(:ci_reports_security_report, type: :dast) }
  let_it_be_with_reload(:scan_dast) { create(:security_scan, scan_type: :dast, build: build_dast) }

  let_it_be_with_reload(:build_cs) { create(:ci_build, :success, name: 'container_scanning', pipeline: pipeline) }
  let_it_be_with_reload(:artifact_cs) { create(:ee_ci_job_artifact, :container_scanning, job: build_cs) }
  let_it_be_with_reload(:report_cs) { create(:ci_reports_security_report, type: :container_scanning) }
  let_it_be_with_reload(:scan_cs) { create(:security_scan, scan_type: :container_scanning, build: build_cs) }

  before_all do
    ds_content = File.read(artifact_ds.file.path)
    Gitlab::Ci::Parsers::Security::DependencyScanning.parse!(ds_content, report_ds)
    report_ds.merge!(report_ds)

    sast_content = File.read(artifact_sast.file.path)
    Gitlab::Ci::Parsers::Security::Sast.parse!(sast_content, report_sast)
    report_sast.merge!(report_sast)

    dast_content = File.read(artifact_dast.file.path)
    Gitlab::Ci::Parsers::Security::Dast.parse!(dast_content, report_dast)
    report_dast.merge!(report_dast)

    cs_content = File.read(artifact_cs.file.path)
    Gitlab::Ci::Parsers::Security::ContainerScanning.parse!(cs_content, report_cs)
    report_cs.merge!(report_cs)

    { artifact_cs => report_cs, artifact_dast => report_dast, artifact_ds => report_ds, artifact_sast => report_sast }.each do |artifact, report|
      report.findings.each do |finding|
        create(
          :security_finding,
          severity: finding.severity,
          uuid: finding.uuid,
          deduplicated: true,
          scan: artifact.job.security_scans.first
        )
      end
    end
  end

  before do
    stub_licensed_features(sast: true, dependency_scanning: true, container_scanning: true, dast: true)
  end

  context 'Some fields are requested' do
    let(:selection_information) do
      {
        dast: [:scanned_resources_count, :vulnerabilities_count],
        container_scanning: [:vulnerabilities_count]
      }
    end

    it 'returns only the request fields' do
      expect(result).to eq({
        dast: { scanned_resources_count: 26, vulnerabilities_count: 20 },
        container_scanning: { vulnerabilities_count: 8 }
      })
    end
  end

  context 'When some fields are not requested' do
    let(:selection_information) do
      {
        dast: [:scanned_resources_count]
      }
    end

    it 'does not make needless queries' do
      expect(::Security::VulnerabilityCountingService).not_to receive(:new)

      expect_next_instance_of(::Security::ScannedResourcesCountingService, anything, ['dast']) do |service|
        expect(service).to receive(:execute).and_return({})
      end

      result
    end
  end

  context 'when scanned resources are not requested' do
    let(:selection_information) do
      {
        dast: [:vulnerabilities_count],
        container_scanning: [:vulnerabilities_count]
      }
    end

    it 'does not download the artifact' do
      expect(pipeline).not_to receive(:security_reports)

      result
    end
  end

  context 'when the scans is requested' do
    let(:selection_information) { { dast: [:scans] } }

    it 'responds with the scan information' do
      expect(result).to include(dast: { scans: [scan_dast] })
    end
  end

  context 'All fields are requested' do
    let(:selection_information) do
      {
        dast: [:scanned_resources_count, :vulnerabilities_count, :scanned_resources, :scanned_resources_csv_path],
        sast: [:scanned_resources_count, :vulnerabilities_count],
        container_scanning: [:scanned_resources_count, :vulnerabilities_count],
        dependency_scanning: [:scanned_resources_count, :vulnerabilities_count]
      }
    end

    it 'returns the scanned_resources_count' do
      expect(result).to match(a_hash_including(
        dast: a_hash_including(scanned_resources_count: 26),
        sast: a_hash_including(scanned_resources_count: 0),
        container_scanning: a_hash_including(scanned_resources_count: 0),
        dependency_scanning: a_hash_including(scanned_resources_count: 0)
      ))
    end

    it 'returns the vulnerability count' do
      expect(result).to match(a_hash_including(
        dast: a_hash_including(vulnerabilities_count: 20),
        sast: a_hash_including(vulnerabilities_count: 5),
        container_scanning: a_hash_including(vulnerabilities_count: 8),
        dependency_scanning: a_hash_including(vulnerabilities_count: 4)
      ))
    end

    it 'returns the scanned resources limited to 20' do
      expect(result[:dast][:scanned_resources].length).to eq(20)
    end

    it 'returns the scanned_resources_csv_path' do
      expected_path = Gitlab::Routing.url_helpers.project_security_scanned_resources_path(
        pipeline.project,
        format: :csv,
        pipeline_id: pipeline.id
      )

      expect(result[:dast][:scanned_resources_csv_path]).to eq(expected_path)
    end

    context 'When no security scans ran' do
      let(:pipeline) { create(:ci_pipeline, :success) }

      it 'returns nil' do
        expect(result[:dast]).to be_nil
      end
    end
  end

  context 'When there is a scan but no findings' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, :success) }
    let(:selection_information) do
      {
        dast: [:scanned_resources_count, :vulnerabilities_count],
        sast: [:vulnerabilities_count]
      }
    end

    before do
      build_dast = create(:ci_build, :success, name: 'dast', pipeline: pipeline)

      create(:security_scan, scan_type: :dast, build: build_dast)
    end

    it 'still returns data for the report ran' do
      expect(result[:dast]).not_to be_nil
      expect(result[:sast]).to be_nil
      expect(result[:container_scanning]).to be_nil
      expect(result[:dependency_scanning]).to be_nil
    end
  end

  describe 'scanned resources limits' do
    let(:selection_information) do
      {
        dast: [:scanned_resources_count, :scanned_resources, :vulnerabilities_count],
        sast: [:vulnerabilities_count]
      }
    end

    let(:scanned_resources_count) { 26 }

    shared_examples 'returns an error for the scanned resources fields without parsing' do
      it 'returns an error instead of the scanned resources', :aggregate_failures do
        # fabricate! creates the parser for each report, so no calls means nothing was parsed.
        expect(Gitlab::Ci::Parsers).not_to receive(:fabricate!)

        expect(result[:dast][:scanned_resources_count]).to be_a(GraphQL::ExecutionError)
        expect(result[:dast][:scanned_resources_count].message).to eq(error_message)
        expect(result[:dast][:scanned_resources]).to be_a(GraphQL::ExecutionError)
        expect(result[:dast][:vulnerabilities_count]).to eq(20)
        expect(result[:sast][:vulnerabilities_count]).to eq(5)
      end

      context 'when the scanned_resources_graphql_limits feature flag is disabled' do
        before do
          stub_feature_flags(scanned_resources_graphql_limits: false)
        end

        it 'returns the scanned resources' do
          expect(result[:dast][:scanned_resources_count]).to eq(scanned_resources_count)
        end
      end
    end

    context 'when the DAST artifacts are within the limits' do
      it 'returns the scanned resources' do
        expect(result[:dast][:scanned_resources_count]).to eq(26)
      end
    end

    context 'when the limit settings are 0, the default' do
      before do
        artifact_dast.update_column(:size, 1.gigabyte)
      end

      it 'returns the scanned resources, however large the artifacts' do
        expect(result[:dast][:scanned_resources_count]).to eq(26)
      end
    end

    context 'when there are too many DAST artifacts' do
      let(:error_message) { 'Scanned resources are too large to load for this pipeline.' }

      # The second artifact's scanned resources are added to the first artifact's 26.
      let(:scanned_resources_count) { 32 }

      before do
        # The pipeline gets a second DAST artifact, under the size limit, so only the count limit is exceeded.
        stub_application_setting(scanned_resources_artifacts_count_limit: 1)

        create(:ci_build, :success, name: 'dast_2', pipeline: pipeline) do |build|
          create(:ee_ci_job_artifact, :dast, job: build)
        end
      end

      it_behaves_like 'returns an error for the scanned resources fields without parsing'
    end

    context 'when the DAST artifacts are too large' do
      let(:error_message) { 'Scanned resources are too large to load for this pipeline.' }

      before do
        # The pipeline has one DAST artifact, under the count limit, so only the size limit is exceeded.
        stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

        artifact_dast.update_column(:size, 2.megabytes)
      end

      it_behaves_like 'returns an error for the scanned resources fields without parsing'
    end

    context 'when the user is rate limited' do
      let(:error_message) { 'Too many scanned resources requests. Try again later.' }

      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:scanned_resources_graphql, scope: { user: user })
          .and_return(true)
      end

      it_behaves_like 'returns an error for the scanned resources fields without parsing'
    end

    context 'when a child pipeline takes the DAST artifacts over the count limit' do
      before do
        # The second DAST artifact is on a child pipeline, so the limit only trips if child pipelines are counted.
        stub_application_setting(scanned_resources_artifacts_count_limit: 1)

        child_pipeline = create(:ci_pipeline, :success, child_of: pipeline)
        create(:ci_build, :success, name: 'child_dast', pipeline: child_pipeline) do |build|
          create(:ee_ci_job_artifact, :dast, job: build)
        end
      end

      it 'returns the error for the scanned resources fields' do
        expect(result[:dast][:scanned_resources_count]).to be_a(GraphQL::ExecutionError).and have_attributes(
          message: 'Scanned resources are too large to load for this pipeline.'
        )
      end
    end

    context 'when an API fuzzing artifact takes the pipeline over the count limit' do
      before do
        # With the DAST artifact, this makes 2, so the limit only trips if API fuzzing artifacts are counted.
        stub_application_setting(scanned_resources_artifacts_count_limit: 1)

        create(:ci_build, :success, name: 'api_fuzzing', pipeline: pipeline) do |build|
          create(:ee_ci_job_artifact, :api_fuzzing, job: build)
        end
      end

      it 'returns the error for the scanned resources fields' do
        expect(result[:dast][:scanned_resources_count]).to be_a(GraphQL::ExecutionError).and have_attributes(
          message: 'Scanned resources are too large to load for this pipeline.'
        )
      end
    end

    context 'when the DAST build has other large artifacts' do
      before do
        # Only DAST and API fuzzing artifacts count, so the large archive must not trip the size limit.
        stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

        artifact_dast.update_column(:size, 1.kilobyte)
        create(:ci_job_artifact, :archive, job: build_dast).update_column(:size, 2.megabytes)
      end

      it 'returns the scanned resources' do
        expect(result[:dast][:scanned_resources_count]).to eq(26)
      end
    end

    context 'when the number of DAST artifacts equals the count limit' do
      before do
        stub_application_setting(scanned_resources_artifacts_count_limit: 1)
      end

      it 'returns the scanned resources' do
        expect(result[:dast][:scanned_resources_count]).to eq(26)
      end
    end

    context 'when the size of the DAST artifacts equals the size limit' do
      before do
        stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

        artifact_dast.update_column(:size, 1.megabyte)
      end

      it 'returns the scanned resources' do
        expect(result[:dast][:scanned_resources_count]).to eq(26)
      end
    end

    context 'when there are more DAST builds than the count limit' do
      before do
        stub_application_setting(scanned_resources_artifacts_count_limit: 1)

        2.times do |index|
          create(:ci_build, :success, name: "dast_#{index}", pipeline: pipeline) do |build|
            create(:ee_ci_job_artifact, :dast, job: build)
          end
        end
      end

      it 'loads at most one build more than the limit', :aggregate_failures do
        recorder = ActiveRecord::QueryRecorder.new { result }

        expect(recorder.log).to include(a_string_matching(/FROM "p_ci_builds".*LIMIT 2/m))
        expect(result[:dast][:scanned_resources_count]).to be_a(GraphQL::ExecutionError)
      end
    end

    context 'when the pipeline is rejected as too large' do
      before do
        stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

        artifact_dast.update_column(:size, 2.megabytes)
      end

      it 'still counts the pipeline against the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

        result

        expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
          .with(:scanned_resources_graphql, scope: { user: user }).once
      end
    end

    context 'when both scanned resources fields are requested' do
      let(:selection_information) { { dast: [:scanned_resources_count, :scanned_resources] } }

      it 'counts the pipeline against the rate limit once' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

        result

        expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
          .with(:scanned_resources_graphql, scope: { user: user }).once
      end
    end

    context 'when scanned resources are requested for both DAST and SAST' do
      let(:selection_information) do
        { dast: [:scanned_resources_count], sast: [:scanned_resources_count] }
      end

      shared_examples 'does not parse the DAST report' do
        it 'returns the error for DAST and zero for SAST, without parsing DAST', :aggregate_failures do
          allow(Gitlab::Ci::Parsers).to receive(:fabricate!).and_call_original

          expect(result[:dast][:scanned_resources_count]).to be_a(GraphQL::ExecutionError)
          expect(result[:sast][:scanned_resources_count]).to eq(0)
          expect(Gitlab::Ci::Parsers).not_to have_received(:fabricate!)
            .with(satisfy { |type| type.to_s == 'dast' }, any_args)
        end
      end

      context 'when the DAST artifacts exceed the limits' do
        before do
          stub_application_setting(scanned_resources_artifacts_size_limit_megabytes: 1)

          artifact_dast.update_column(:size, 2.megabytes)
        end

        it_behaves_like 'does not parse the DAST report'
      end

      context 'when the user is rate limited' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(:scanned_resources_graphql, scope: { user: user })
            .and_return(true)
        end

        it_behaves_like 'does not parse the DAST report'
      end
    end

    context 'when only report types without scanned resources are requested' do
      let(:selection_information) { { sast: [:scanned_resources_count] } }

      it 'does not count the request against the rate limit' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
          .with(:scanned_resources_graphql, anything)

        result
      end
    end
  end
end
