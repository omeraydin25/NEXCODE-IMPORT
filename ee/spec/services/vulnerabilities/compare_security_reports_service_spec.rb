# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::CompareSecurityReportsService, :clean_gitlab_redis_shared_state, feature_category: :vulnerability_management do
  subject(:comparison) { service.execute(base_pipeline, head_pipeline) }

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { project.owner.tap { |user| user.namespace.create_namespace_settings } }
  # Each pipeline gets a unique sha so pipelines of the same project are not
  # treated as related pipelines (see the 'aggregation of related pipelines
  # with the same sha' block for the same-sha behavior).
  let_it_be(:test_pipelines) do
    {
      default_base: create(:ee_ci_pipeline, sha: SecureRandom.hex(20)),
      with_dependency_scanning_report: create(:ee_ci_pipeline, :with_dependency_scanning_report, project: project,
        sha: SecureRandom.hex(20)),
      with_container_scanning_report: create(:ee_ci_pipeline, :with_container_scanning_report, project: project,
        sha: SecureRandom.hex(20)),
      with_dast_report: create(:ee_ci_pipeline, :with_dast_report, project: project, sha: SecureRandom.hex(20)),
      with_sast_report: create(:ee_ci_pipeline, :with_sast_report, project: project, sha: SecureRandom.hex(20)),
      with_secret_detection_report: create(:ee_ci_pipeline, :with_secret_detection_report, project: project,
        sha: SecureRandom.hex(20)),
      with_dependency_scanning_feature_branch: create(:ee_ci_pipeline, :with_dependency_scanning_feature_branch,
        project: project, sha: SecureRandom.hex(20)),
      with_container_scanning_feature_branch: create(:ee_ci_pipeline, :with_container_scanning_feature_branch,
        project: project, sha: SecureRandom.hex(20)),
      with_dast_feature_branch: create(:ee_ci_pipeline, :with_dast_feature_branch, project: project,
        sha: SecureRandom.hex(20)),
      with_sast_feature_branch: create(:ee_ci_pipeline, :with_sast_feature_branch, project: project,
        sha: SecureRandom.hex(20)),
      with_secret_detection_feature_branch: create(:ee_ci_pipeline, :with_secret_detection_feature_branch,
        project: project, sha: SecureRandom.hex(20)),
      with_corrupted_dependency_scanning_report: create(:ee_ci_pipeline, :with_corrupted_dependency_scanning_report,
        project: project, sha: SecureRandom.hex(20)),
      with_corrupted_container_scanning_report: create(:ee_ci_pipeline, :with_corrupted_container_scanning_report,
        project: project, sha: SecureRandom.hex(20)),
      advanced_sast: create(:ee_ci_pipeline, :advanced_sast, project: project, sha: SecureRandom.hex(20)),
      sast_differential_scan: create(:ee_ci_pipeline, :sast_differential_scan, project: project,
        sha: SecureRandom.hex(20))
    }
  end

  let(:params) { { report_type: scan_type.to_s } }
  let(:service) { described_class.new(project, current_user, params) }

  # This method creates a pipeline with multiple security scans and findings.
  # It allows associating each scan with a specific scanner and configuring
  # whether the scan is partial or not.
  def create_pipeline_with_scans_and_findings(configs, project:)
    pipeline = create(:ee_ci_pipeline, project: project, status: :success, sha: SecureRandom.hex(20))

    configs.each do |config|
      scan_type = config[:scan_type]
      scanner = config[:scanner]
      build_trait = config[:build_trait]
      finding_uuid = config.fetch(:finding_uuid, SecureRandom.uuid)
      is_partial = config.fetch(:partial, false)

      build = create(:ee_ci_build, build_trait, pipeline: pipeline, project: project)

      scan = create(
        :security_scan,
        build: build,
        status: :succeeded,
        project: project,
        pipeline: pipeline,
        scan_type: scan_type
      )

      create(:vulnerabilities_partial_scan, scan: scan) if is_partial

      # Create finding with the specified scanner
      create(
        :security_finding,
        :with_finding_data,
        uuid: finding_uuid,
        deduplicated: true,
        scan: scan,
        scanner: scanner
      )
    end

    pipeline
  end

  def create_scan_with_findings(scan_type, pipeline, count = 1, partial: false)
    scan = create(
      :security_scan,
      :latest_successful,
      project: project,
      pipeline: pipeline,
      scan_type: scan_type
    )

    create(:vulnerabilities_partial_scan, scan: scan) if partial

    create_list(
      :security_finding,
      count,
      :with_finding_data,
      deduplicated: true,
      scan: scan
    )
  end

  before_all do
    create_scan_with_findings('dependency_scanning', test_pipelines[:with_dependency_scanning_report], 4)
    create_scan_with_findings('container_scanning', test_pipelines[:with_container_scanning_report], 8)
    create_scan_with_findings('dast', test_pipelines[:with_dast_report], 20)
    create_scan_with_findings('sast', test_pipelines[:with_sast_report], 5)
    create_scan_with_findings('secret_detection', test_pipelines[:with_secret_detection_report])
    create_scan_with_findings('dependency_scanning', test_pipelines[:with_dependency_scanning_feature_branch], 4)
    create_scan_with_findings('container_scanning', test_pipelines[:with_container_scanning_feature_branch], 8)
    create_scan_with_findings('dast', test_pipelines[:with_dast_feature_branch], 20)
    create_scan_with_findings('sast', test_pipelines[:with_sast_feature_branch], 5)
    create_scan_with_findings('sast', test_pipelines[:advanced_sast], 7)
    create_scan_with_findings('sast', test_pipelines[:sast_differential_scan], 7, partial: true)
    create_scan_with_findings('secret_detection', test_pipelines[:with_secret_detection_feature_branch])
  end

  shared_examples_for 'serializes `found_by_pipeline` attribute' do
    let(:first_added_finding) { comparison.dig(:data, 'added').first }
    let(:first_fixed_finding) { comparison.dig(:data, 'fixed').first }

    it 'sets correct `found_by_pipeline` attribute' do
      expect(first_added_finding.dig('found_by_pipeline', 'iid')).to eq(head_pipeline.iid)
      expect(first_fixed_finding.dig('found_by_pipeline', 'iid')).to eq(base_pipeline.iid)
    end
  end

  shared_examples_for 'when only the head pipeline has a report' do
    let(:base_pipeline) { test_pipelines[:default_base] }
    let(:head_pipeline) { test_pipelines[:"with_#{scan_type}_report"] }

    it 'reports the new vulnerabilities, while not changing the counts of fixed vulnerabilities' do
      expect(comparison[:status]).to eq(:parsed)
      expect(comparison[:data]['added'].count).to eq(num_findings_in_fixture)
      expect(comparison[:data]['fixed'].count).to eq(0)
    end
  end

  shared_examples_for 'when base and head pipelines have scanning reports' do
    let_it_be(:base_pipeline) { test_pipelines[:"with_#{scan_type}_report"] }
    let_it_be(:head_pipeline) { test_pipelines[:"with_#{scan_type}_feature_branch"] }
    let(:expected_payload_fields) do
      %w[create_vulnerability_feedback_issue_path create_vulnerability_feedback_merge_request_path
        create_vulnerability_feedback_dismissal_path]
    end

    it 'reports status as parsed' do
      expect(comparison[:status]).to eq(:parsed)
    end

    it 'populates fields based on current_user' do
      payload = comparison[:data]['added'].first
      expected_payload_fields.each { |f| expect(payload[f]).to be_present }
      expect(service.current_user).to eq(current_user)
    end

    it 'reports added vulnerabilities' do
      expect(comparison[:data]['added'].size).to eq(num_added_findings)
    end

    it 'reports fixed vulnerabilities' do
      expect(comparison[:data]['fixed'].size).to eq(num_fixed_findings)
    end
  end

  shared_examples_for 'when head pipeline has corrupted scanning reports' do
    let_it_be(:base_pipeline) { test_pipelines[:"with_corrupted_#{scan_type}_report"] }
    let_it_be(:head_pipeline) { test_pipelines[:"with_corrupted_#{scan_type}_report"] }

    it 'returns status and error message' do
      expect(comparison[:status]).to eq(:error)
      expect(comparison[:status_reason]).to include('JSON parsing failed')
    end

    it 'returns status and error message when pipeline is nil' do
      result = service.execute(nil, head_pipeline)

      expect(result[:status]).to eq(:error)
      expect(result[:status_reason]).to include('JSON parsing failed')
    end
  end

  shared_examples_for 'when a pipeline has scan that is not in the `succeeded` state' do
    let_it_be(:base_pipeline) { test_pipelines[:default_base] }
    let_it_be(:head_pipeline) { test_pipelines[:"with_#{scan_type}_feature_branch"] }

    let_it_be(:incomplete_scan) do
      create(
        :security_scan,
        build: head_pipeline.builds.last,
        status: :created,
        scan_type: scan_type
      )
    end

    it 'reports status as parsing' do
      expect(comparison[:status]).to eq(:parsing)
    end

    it 'has the parsing payload' do
      payload = comparison[:key]
      expect(payload).to include(base_pipeline.id, head_pipeline.id)
    end
  end

  describe '#execute' do
    before do
      stub_licensed_features(security_dashboard: true, scan_type => true)
    end

    context 'when there is a different scan in the same build that is not ready yet' do
      let_it_be(:scan_type) { :dependency_scanning }
      let_it_be(:base_pipeline) { test_pipelines[:default_base] }
      let_it_be(:head_pipeline) { test_pipelines[:with_dependency_scanning_feature_branch] }
      let_it_be(:incomplete_scan) do
        create(
          :security_scan,
          build: head_pipeline.builds.last,
          status: :created,
          scan_type: :container_scanning
        )
      end

      let_it_be(:complete_scan) do
        create(
          :security_scan,
          :latest_successful,
          project: project,
          build: head_pipeline.builds.last,
          scan_type: scan_type
        )
      end

      it 'reports status as parsed' do
        expect(comparison[:status]).to eq(:parsed)
      end
    end

    # The frontend shows a report as "not compared" when `base_report_created_at` is nil.
    context 'when there is no base pipeline' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { nil }
      let_it_be(:head_pipeline) { test_pipelines[:with_sast_feature_branch] }

      it 'reports every head finding as added without a base report creation time', :aggregate_failures do
        expect(comparison[:status]).to eq(:parsed)
        expect(comparison[:data]['base_report_created_at']).to be_nil
        expect(comparison[:data]['added'].size).to eq(5)
        expect(comparison[:data]['fixed']).to be_empty
      end
    end

    context 'when there is a base pipeline' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { test_pipelines[:with_sast_report] }
      let_it_be(:head_pipeline) { test_pipelines[:with_sast_feature_branch] }

      it 'reports the base report creation time' do
        expect(comparison[:data]['base_report_created_at']).to be_present
      end
    end

    context 'when the head pipeline has a report that is not ingested yet' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { test_pipelines[:default_base] }
      let_it_be(:head_pipeline) do
        create(:ee_ci_pipeline, :with_sast_feature_branch, project: project, sha: SecureRandom.hex(20),
          finished_at: Time.current)
      end

      it 'reports status as parsing' do
        expect(comparison[:status]).to eq(:parsing)
      end

      context 'when the comparison is for a report type the pipeline does not have' do
        let(:params) { { report_type: 'dast' } }

        it 'reports status as parsing' do
          expect(comparison[:status]).to eq(:parsing)
        end
      end

      context 'when the report is ingested' do
        before do
          create_scan_with_findings('sast', head_pipeline, 2)
        end

        it 'reports the added findings', :aggregate_failures do
          expect(comparison[:status]).to eq(:parsed)
          expect(comparison[:data]['added'].size).to eq(2)
        end

        context 'when the base pipeline finished recently without any security reports' do
          let_it_be(:base_pipeline) do
            create(:ee_ci_pipeline, project: project, sha: SecureRandom.hex(20), finished_at: Time.current)
          end

          it 'reports status as parsed' do
            expect(comparison[:status]).to eq(:parsed)
          end
        end
      end

      context 'when a child pipeline has a report that is not ingested yet' do
        let_it_be(:child_pipeline) do
          create(:ee_ci_pipeline, :with_sast_feature_branch, child_of: head_pipeline, finished_at: Time.current)
        end

        before do
          create_scan_with_findings('sast', head_pipeline)
        end

        it 'reports status as parsing' do
          expect(comparison[:status]).to eq(:parsing)
        end

        context 'when the child pipeline report is ingested too' do
          before do
            create_scan_with_findings('sast', child_pipeline)
          end

          it 'reports status as parsed' do
            expect(comparison[:status]).to eq(:parsed)
          end
        end
      end

      context 'when another report type is already ingested' do
        let(:params) { { report_type: 'dast' } }

        before do
          create(:security_scan, :latest_successful, scan_type: :sast, build: head_pipeline.builds.last)
        end

        it 'reports status as parsed' do
          expect(comparison[:status]).to eq(:parsed)
        end
      end

      context 'when the report is stored from an artifact of another file type' do
        let(:head_pipeline) do
          create(:ee_ci_pipeline, project: project, sha: SecureRandom.hex(20), status: :success,
            finished_at: Time.current).tap do |pipeline|
            build = create(:ee_ci_build, :success, pipeline: pipeline, project: project)
            create(:ee_ci_job_artifact, artifact_trait, job: build, project: project)
          end
        end

        context 'with a CycloneDX dependency scanning report' do
          let(:params) { { report_type: 'dependency_scanning' } }
          let(:artifact_trait) { :cyclonedx_dependency_scanning }

          it 'reports status as parsing' do
            expect(comparison[:status]).to eq(:parsing)
          end
        end

        context 'with a SARIF report' do
          let(:artifact_trait) { :sarif }

          it 'reports status as parsing' do
            expect(comparison[:status]).to eq(:parsing)
          end
        end
      end

      context 'when the pipeline is blocked on a manual job' do
        let_it_be(:head_pipeline) do
          create(:ee_ci_pipeline, :with_sast_feature_branch, project: project, sha: SecureRandom.hex(20),
            status: :manual, finished_at: nil)
        end

        it 'reports status as parsing' do
          expect(comparison[:status]).to eq(:parsing)
        end

        context 'when it became manual longer ago than the ingestion wait' do
          before do
            travel(::Security::ScanResultPolicies::UnblockPendingMergeRequestViolationsWorker::MAX_INGESTION_WAIT +
              1.minute)
          end

          it 'reports status as parsed' do
            expect(comparison[:status]).to eq(:parsed)
          end
        end
      end

      context 'when the pipeline finished longer ago than the ingestion wait' do
        before do
          travel(::Security::ScanResultPolicies::UnblockPendingMergeRequestViolationsWorker::MAX_INGESTION_WAIT +
            1.minute)
        end

        it 'reports status as parsed' do
          expect(comparison[:status]).to eq(:parsed)
        end
      end
    end

    context 'with dependency_scanning' do
      let_it_be(:scan_type) { :dependency_scanning }

      it_behaves_like 'when only the head pipeline has a report' do
        let(:num_findings_in_fixture) { 4 }
      end

      it_behaves_like 'when base and head pipelines have scanning reports' do
        let(:num_fixed_findings) { 4 }
        let(:num_added_findings) { 4 }

        it_behaves_like 'serializes `found_by_pipeline` attribute'
      end

      it_behaves_like 'when a pipeline has scan that is not in the `succeeded` state'
    end

    context 'with container_scanning' do
      let_it_be(:scan_type) { :container_scanning }

      it_behaves_like 'when only the head pipeline has a report' do
        let(:num_findings_in_fixture) { 8 }
      end

      it_behaves_like 'when base and head pipelines have scanning reports' do
        let(:num_fixed_findings) { 8 }
        let(:num_added_findings) { 8 }

        it_behaves_like 'serializes `found_by_pipeline` attribute'
      end

      it_behaves_like 'when a pipeline has scan that is not in the `succeeded` state'
    end

    context 'with dast' do
      let_it_be(:scan_type) { :dast }

      it_behaves_like 'when only the head pipeline has a report' do
        let(:num_findings_in_fixture) { 20 }
      end

      it_behaves_like 'when base and head pipelines have scanning reports' do
        let(:num_fixed_findings) { 20 }
        let(:num_added_findings) { 20 }

        it_behaves_like 'serializes `found_by_pipeline` attribute'
      end

      it_behaves_like 'when a pipeline has scan that is not in the `succeeded` state'
    end

    context 'with sast' do
      let_it_be(:scan_type) { :sast }

      it_behaves_like 'when only the head pipeline has a report' do
        let(:num_findings_in_fixture) { 5 }
      end

      it_behaves_like 'when base and head pipelines have scanning reports' do
        let(:num_fixed_findings) { 5 }
        let(:num_added_findings) { 5 }

        it_behaves_like 'serializes `found_by_pipeline` attribute'
      end

      it_behaves_like 'when a pipeline has scan that is not in the `succeeded` state'

      context 'when scan_mode is partial' do
        let(:params) { { report_type: 'sast', scan_mode: 'partial' } }

        it_behaves_like 'when only the head pipeline has a report' do
          let_it_be(:head_pipeline) { test_pipelines[:sast_differential_scan] }
          let(:num_findings_in_fixture) { 7 }
        end

        it_behaves_like 'when base and head pipelines have scanning reports' do
          let_it_be(:base_pipeline) { test_pipelines[:advanced_sast] }
          let_it_be(:head_pipeline) { test_pipelines[:sast_differential_scan] }

          # For partial scans we hide the fixed findings since we don't have full coverage.
          let(:num_fixed_findings) { 0 }
          let(:num_added_findings) { 7 }
        end

        context 'when base pipeline contains the same findings' do
          let_it_be(:base_pipeline) { create(:ee_ci_pipeline, :advanced_sast, project: project) }
          let_it_be(:head_pipeline) { create(:ee_ci_pipeline, :sast_differential_scan, project: project) }
          # We need to set explict uuids on the findings to test this
          let_it_be(:base_pipeline_uuids) { Array.new(3).map { SecureRandom.uuid } }
          let_it_be(:new_finding_uuid) { SecureRandom.uuid }
          let_it_be(:head_pipeline_uuids) { base_pipeline_uuids + [new_finding_uuid] }
          let_it_be(:base_scan) do
            create(
              :security_scan,
              :latest_successful,
              project: project,
              pipeline: base_pipeline,
              scan_type: scan_type
            )
          end

          let_it_be(:head_scan) do
            create(
              :security_scan,
              :latest_successful,
              project: project,
              pipeline: head_pipeline,
              scan_type: scan_type
            ).tap { |scan| create(:vulnerabilities_partial_scan, scan: scan) }
          end

          before_all do
            base_pipeline_uuids.each do |uuid|
              create(
                :security_finding,
                :with_finding_data,
                uuid: uuid,
                deduplicated: true,
                scan: base_scan
              )
            end

            head_pipeline_uuids.each do |uuid|
              create(
                :security_finding,
                :with_finding_data,
                uuid: uuid,
                deduplicated: true,
                scan: head_scan
              )
            end
          end

          it 'adds only the new finding' do
            added = comparison.dig(:data, 'added')

            expect(added.size).to eq(1)
            expect(added.first['uuid']).to eq(new_finding_uuid)
          end
        end
      end

      context 'when scan_mode is full and head pipeline contains both full and partial scans' do
        let(:params) { { report_type: 'sast', scan_mode: 'full' } }

        let_it_be(:semgrep_scanner) { create(:vulnerabilities_scanner, project: project, external_id: 'semgrep') }
        let_it_be(:advanced_sast_scanner) do
          create(:vulnerabilities_scanner, project: project, external_id: 'gitlab-advanced-sast')
        end

        let_it_be(:semgrep_base_uuid) { SecureRandom.uuid }
        let_it_be(:semgrep_head_uuid) { SecureRandom.uuid }

        # Create base pipeline with full scans for both semgrep and advanced SAST
        let_it_be(:base_pipeline) do
          create_pipeline_with_scans_and_findings(
            [
              { scan_type: 'sast', scanner: semgrep_scanner,
                build_trait: :sast_semgrep, finding_uuid: semgrep_base_uuid },
              { scan_type: 'sast', scanner: advanced_sast_scanner,
                build_trait: :advanced_sast }
            ],
            project: project
          )
        end

        # Create head pipeline with semgrep and partial advanced SAST scans
        let_it_be(:head_pipeline) do
          create_pipeline_with_scans_and_findings(
            [
              { scan_type: 'sast', scanner: semgrep_scanner,
                build_trait: :sast_semgrep, finding_uuid: semgrep_head_uuid },
              { scan_type: 'sast', scanner: advanced_sast_scanner,
                build_trait: :sast_differential_scan, partial: true }
            ],
            project: project
          )
        end

        let(:fixed_findings) { comparison[:data]['fixed'] }
        let(:added_findings) { comparison[:data]['added'] }

        it 'includes only findings from full scanners in fixed list' do
          expect(fixed_findings.count).to eq(1)
          expect(fixed_findings.first['uuid']).to eq(semgrep_base_uuid)
        end

        it 'includes only full scan findings in added list' do
          expect(added_findings.count).to eq(1)
          expect(added_findings.first['uuid']).to eq(semgrep_head_uuid)
        end

        it 'resolves the partial scan scanners to the project scanner ids' do
          expect(Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer).to receive(:new)
            .with(project, hash_including(partial_scan_scanner_ids: [advanced_sast_scanner.id]))
            .and_call_original

          comparison
        end

        shared_examples_for 'no partial scan scanner ids' do
          it 'passes an empty list to the comparer' do
            expect(Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer).to receive(:new)
              .with(project, hash_including(partial_scan_scanner_ids: [])).and_call_original

            comparison
          end
        end

        context 'when the partial scan artifact has no security report' do
          before do
            stub_partial_scan_artifact(security_report: nil)
          end

          it_behaves_like 'no partial scan scanner ids'
        end

        context 'when the partial scan report has no scanner' do
          before do
            stub_partial_scan_artifact(security_report: instance_double(
              Gitlab::Ci::Reports::Security::Report, scanner: nil
            ))
          end

          it_behaves_like 'no partial scan scanner ids'
        end

        def stub_partial_scan_artifact(security_report:)
          artifact = instance_double(Ci::JobArtifact, security_report: security_report)
          relation = head_pipeline.job_artifacts

          allow(relation).to receive(:security_reports_by_build_and_type_pairs).and_return([artifact])
          allow(head_pipeline).to receive(:job_artifacts).and_return(relation)
        end
      end
    end

    context 'with secret detection' do
      let_it_be(:scan_type) { :secret_detection }

      it_behaves_like 'when only the head pipeline has a report' do
        let(:num_findings_in_fixture) { 1 }
      end

      it_behaves_like 'when base and head pipelines have scanning reports' do
        let(:num_fixed_findings) { 0 }
        let(:num_added_findings) { 1 }
        let(:expected_payload_fields) { [] }
      end

      it_behaves_like 'when a pipeline has scan that is not in the `succeeded` state'
    end

    context 'when scan_mode is full and the head pipeline has no partial scans' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { test_pipelines[:with_sast_report] }
      let_it_be(:head_pipeline) { test_pipelines[:with_sast_feature_branch] }
      let(:params) { { report_type: 'sast', scan_mode: 'full' } }

      it 'passes an empty list to the comparer' do
        expect(Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer).to receive(:new)
          .with(project, hash_including(partial_scan_scanner_ids: [])).and_call_original

        expect(comparison[:status]).to eq(:parsed)
      end
    end

    context 'when head_pipeline is nil and scan_mode is full' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { test_pipelines[:with_sast_report] }
      let(:head_pipeline) { nil }
      let(:params) { { report_type: 'sast', scan_mode: 'full' } }

      it 'reports status as parsed' do
        expect(comparison[:status]).to eq(:parsed)
      end
    end

    describe 'order of findings' do
      let(:head_pipeline) { create(:ee_ci_pipeline, :with_sast_report, project: project) }
      let(:base_pipeline) { test_pipelines[:default_base] }
      let(:scan_type) { 'sast' }

      let(:scan) do
        create(
          :security_scan,
          :latest_successful,
          project: project,
          pipeline: head_pipeline,
          scan_type: scan_type
        )
      end

      let!(:medium_finding) do
        create(
          :security_finding,
          :with_finding_data,
          deduplicated: true,
          severity: Enums::Vulnerability.severity_levels[:medium],
          scan: scan
        )
      end

      let!(:high_finding) do
        create(
          :security_finding,
          :with_finding_data,
          deduplicated: true,
          severity: Enums::Vulnerability.severity_levels[:high],
          scan: scan
        )
      end

      let!(:critical_finding) do
        create(
          :security_finding,
          :with_finding_data,
          deduplicated: true,
          severity: Enums::Vulnerability.severity_levels[:critical],
          scan: scan
        )
      end

      it 'returns findings in decreasing order of severity' do
        added_findings_ids = comparison[:data]['added'].pluck("id")

        expect(added_findings_ids[0]).to eq(critical_finding.id)
        expect(added_findings_ids[1]).to eq(high_finding.id)
        expect(added_findings_ids[2]).to eq(medium_finding.id)
      end

      it 'returns findings in decreasing order with no more than MAX_FINDINGS_COUNT findings' do
        stub_const("Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer::MAX_FINDINGS_COUNT", 2)

        added_findings_ids = comparison[:data]['added'].pluck("id")

        expect(added_findings_ids.count).to eq(2)
        expect(added_findings_ids[0]).to eq(critical_finding.id)
        expect(added_findings_ids[1]).to eq(high_finding.id)
      end
    end

    describe 'policy auto-dismissal checks preloading' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { test_pipelines[:default_base] }
      let_it_be(:head_pipeline) { test_pipelines[:with_sast_report] }

      before do
        stub_licensed_features(security_dashboard: true, sast: true, security_orchestration_policies: true)
      end

      context 'when there are no auto-dismiss policies' do
        it 'includes attribute matches_auto_dismiss_policy set to false' do
          expect(comparison.dig(:data, 'added')).to all match a_hash_including('matches_auto_dismiss_policy' => false)
        end
      end

      context 'when there are auto-dismiss policies' do
        let_it_be(:policy) do
          create(:security_policy, :vulnerability_management_policy, :auto_dismiss, linked_projects: [project])
        end

        let_it_be(:rule) do
          create(:vulnerability_management_policy_rule, :detected_file_path,
            security_policy: policy,
            file_path: 'test/**/*')
        end

        let!(:policy_finding) do
          create_scan_with_findings('sast', head_pipeline, 1).first.tap do |finding|
            finding.finding_data['location'] = { file: 'test/sample_spec.rb' }
            finding.save!
          end
        end

        it 'includes the attribute matches_auto_dismiss_policy with the correct value' do
          expect(Security::Findings::PolicyAutoDismissalChecker).to receive(:new).once.and_call_original
          expect(comparison.dig(:data, 'added')).to all include('matches_auto_dismiss_policy')

          matching_findings, non_matching_findings = comparison.dig(:data, 'added').partition do |finding|
            finding['matches_auto_dismiss_policy']
          end

          expect(matching_findings).to all match a_hash_including('matches_auto_dismiss_policy' => true)
          expect(non_matching_findings).to all match a_hash_including('matches_auto_dismiss_policy' => false)
        end

        context 'when feature is not licensed' do
          before do
            stub_licensed_features(security_dashboard: true, sast: true, security_orchestration_policies: false)
          end

          it 'does not include the attribute matches_auto_dismiss_policy' do
            expect(comparison.dig(:data, 'added')).to all match hash_excluding('matches_auto_dismiss_policy')
          end
        end
      end
    end

    describe 'policy severity override checks preloading' do
      let_it_be(:scan_type) { :sast }
      let_it_be(:base_pipeline) { test_pipelines[:default_base] }
      let_it_be(:head_pipeline) { test_pipelines[:with_sast_report] }

      before do
        stub_licensed_features(security_dashboard: true, sast: true, security_orchestration_policies: true)
      end

      context 'when there are no severity override policies' do
        it 'does not include auto_severity_override attribute' do
          expect(comparison.dig(:data, 'added')).to all match hash_excluding('auto_severity_override')
        end
      end

      context 'when there are severity override policies' do
        let_it_be(:policy) do
          create(:security_policy, :vulnerability_management_policy, :severity_override,
            severity_override_operation: 'set', severity_override_value: 'critical',
            linked_projects: [project])
        end

        let_it_be(:rule) do
          create(:vulnerability_management_policy_rule, :detected_file_path,
            security_policy: policy,
            file_path: 'test/**/*')
        end

        let_it_be(:policy_finding) do
          create_scan_with_findings('sast', head_pipeline, 1).first.tap do |finding|
            finding.finding_data['location'] = { file: 'test/sample_spec.rb' }
            finding.severity = Enums::Vulnerability.severity_levels[:low]
            finding.save!
          end
        end

        it 'includes auto_severity_override with the correct value for matching findings' do
          expect(Security::Findings::PolicySeverityOverrideChecker).to receive(:new).once.and_call_original

          matching_findings, non_matching_findings = comparison.dig(:data, 'added').partition do |finding|
            finding['auto_severity_override']
          end

          expect(matching_findings).to all match a_hash_including('auto_severity_override' => 'critical')
          expect(non_matching_findings).to all match hash_excluding('auto_severity_override')
        end

        context 'when feature is not licensed' do
          before do
            stub_licensed_features(security_dashboard: true, sast: true, security_orchestration_policies: false)
          end

          it 'does not include the auto_severity_override attribute' do
            expect(comparison.dig(:data, 'added')).to all match hash_excluding('auto_severity_override')
          end
        end
      end
    end
  end

  describe 'aggregation of related pipelines with the same sha' do
    let_it_be(:related_sha) { '18f6867b6ba00b21b32e6a13511df3af309e6e5c' }

    let_it_be(:base_pipeline) { create(:ee_ci_pipeline, project: project) }
    let_it_be(:mr_pipeline) do
      create(:ee_ci_pipeline, project: project, source: :merge_request_event, sha: related_sha, status: :success)
    end

    let_it_be(:branch_pipeline) do
      create(:ee_ci_pipeline, project: project, source: :push, sha: related_sha, status: :success)
    end

    let_it_be(:shared_finding_uuid) { SecureRandom.uuid }

    let(:head_pipeline) { mr_pipeline }
    let(:scan_type) { :sast }

    before_all do
      mr_scan = create(:security_scan, :latest_successful, project: project, pipeline: mr_pipeline,
        scan_type: 'secret_detection')
      branch_scan = create(:security_scan, :latest_successful, project: project, pipeline: branch_pipeline,
        scan_type: 'secret_detection')

      create(:security_finding, :with_finding_data, deduplicated: true, scan: mr_scan, uuid: shared_finding_uuid)
      create(:security_finding, :with_finding_data, deduplicated: true, scan: branch_scan, uuid: shared_finding_uuid)

      create_scan_with_findings('sast', branch_pipeline, 3)
    end

    it 'includes findings from the related branch pipeline in the comparison' do
      expect(comparison[:status]).to eq(:parsed)
      expect(comparison.dig(:data, 'added').count).to eq(3)
    end

    it 'invalidates the cached comparison when a new related pipeline completes' do
      data = service.execute(base_pipeline, head_pipeline)

      create(:ee_ci_pipeline, project: project, source: :web, sha: related_sha, status: :success)

      expect(described_class.new(project, current_user, params).latest?(base_pipeline, head_pipeline, data))
        .to be(false)
    end

    context 'when the same finding is reported by both pipelines' do
      let(:scan_type) { :secret_detection }

      it 'deduplicates findings by uuid' do
        expect(comparison[:status]).to eq(:parsed)
        expect(comparison.dig(:data, 'added').count).to eq(1)
      end
    end
  end

  describe 'additional head and base pipelines' do
    let_it_be(:scanner) { create(:vulnerabilities_scanner, project: project, external_id: 'gitlab-advanced-sast') }
    let_it_be(:base_pipeline) { test_pipelines[:default_base] }
    let_it_be(:head_pipeline) { test_pipelines[:with_sast_feature_branch] }
    let_it_be(:base_uuid) { SecureRandom.uuid }
    let_it_be(:extra_base) { create_extra_pipeline(:advanced_sast, finding_uuid: base_uuid) }
    let_it_be(:extra_partial) { create_extra_pipeline(:sast_differential_scan, partial: true) }
    let_it_be(:extra_full) { create_extra_pipeline(:advanced_sast) }

    let(:extra_head_ids) { [extra_partial.id] }
    let(:params) do
      { report_type: 'sast', scan_mode: 'full', additional_base_pipeline_ids: [extra_base.id],
        additional_head_pipeline_ids: extra_head_ids }
    end

    def create_extra_pipeline(build_trait, **config)
      create_pipeline_with_scans_and_findings(
        [{ scan_type: 'sast', scanner: scanner, build_trait: build_trait, **config }], project: project
      )
    end

    def expect_partial_scan_scanner_ids(ids)
      expect(Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer).to receive(:new)
        .with(project, hash_including(partial_scan_scanner_ids: ids)).and_call_original
    end

    it 'drops the base findings of a scanner that only scanned partially on the head from fixed' do
      expect_partial_scan_scanner_ids([scanner.id])

      expect(comparison.dig(:data, 'fixed')).to be_empty
    end

    context 'when an additional head pipeline also has a full scan of that scanner' do
      let(:extra_head_ids) { [extra_partial.id, extra_full.id] }

      it 'reports the additional base pipeline findings it no longer detects as fixed' do
        expect_partial_scan_scanner_ids([])

        expect(comparison.dig(:data, 'fixed').pluck('uuid')).to include(base_uuid)
      end
    end

    it 'invalidates a cached comparison once an additional head pipeline is added' do
      data = described_class.new(project, current_user, params.except(:additional_head_pipeline_ids))
        .execute(base_pipeline, head_pipeline)

      expect(service.latest?(base_pipeline, head_pipeline, data)).to be(false)
    end
  end

  describe 'lean comparison' do
    let_it_be(:scan_type) { :sast }
    let_it_be(:base_pipeline) { test_pipelines[:with_sast_report] }
    let_it_be(:head_pipeline) { test_pipelines[:with_sast_feature_branch] }

    before do
      stub_licensed_features(security_dashboard: true, sast: true)
    end

    it 'loads lean findings and lets the comparer reload the added and fixed ones' do
      expect(Security::FindingsFinder).to receive(:new)
        .with(anything, params: hash_including(lean: true)).twice.and_call_original
      expect(Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer).to receive(:new)
        .with(project, hash_including(lean_findings: true)).and_call_original

      expect(comparison[:status]).to eq(:parsed)
    end

    describe 'truncation logging' do
      it 'does not log when no scan and severity exceeds the limit' do
        expect(Gitlab::AppJsonLogger).not_to receive(:info)
          .with(hash_including('message' => 'Security report comparison truncated'))

        comparison
      end

      context 'when a scan and severity exceeds the limit' do
        before do
          stub_const('Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer::LARGER_MAX_COMPARED_FINDINGS', 1)
          allow(Gitlab::AppJsonLogger).to receive(:info)
        end

        it 'logs the truncated scans for each pipeline' do
          comparison

          [[base_pipeline, 'base'], [head_pipeline, 'head']].each do |pipeline, role|
            expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
              'message' => 'Security report comparison truncated',
              'gl_project_id' => project.id,
              'gl_pipeline_id' => pipeline.id,
              'pipeline_role' => role,
              'report_type' => 'sast',
              'limit' => 1,
              'truncated_scans' => include(a_hash_including(scan_id: pipeline.security_scans.first.id))
            ))
          end
        end

        context 'with a partial scan comparison' do
          let(:params) { { report_type: scan_type.to_s, scan_mode: 'partial' } }

          it 'logs the scan mode the base pipeline was queried with' do
            comparison

            expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
              'message' => 'Security report comparison truncated',
              'gl_pipeline_id' => base_pipeline.id,
              'scan_mode' => 'full'
            ))
          end
        end
      end
    end
  end

  describe 'findings limit' do
    let_it_be(:scan_type) { :sast }
    let_it_be(:base_pipeline) { test_pipelines[:with_sast_report] }
    let_it_be(:head_pipeline) { test_pipelines[:with_sast_feature_branch] }

    let(:comparer_class) { Gitlab::Ci::Reports::Security::SecurityFindingsReportsComparer }

    before do
      stub_licensed_features(security_dashboard: true, sast: true)
    end

    shared_examples 'loads findings with limit' do |constant|
      it "passes #{constant} to the finder" do
        expect(Security::FindingsFinder).to receive(:new)
          .with(anything, params: hash_including(limit: comparer_class.const_get(constant, false)))
          .twice.and_call_original

        expect(comparison[:status]).to eq(:parsed)
      end
    end

    it_behaves_like 'loads findings with limit', :LARGER_MAX_COMPARED_FINDINGS

    context 'when security_mr_reports_larger_comparison_set is disabled' do
      before do
        stub_feature_flags(security_mr_reports_larger_comparison_set: false)
      end

      it_behaves_like 'loads findings with limit', :MAX_COMPARED_FINDINGS
    end
  end
end
