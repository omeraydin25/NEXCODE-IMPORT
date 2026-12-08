# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  using RSpec::Parameterized::TableSyntax

  describe '#execute' do
    include_context 'with update approvals service execute setup'

    context 'when security scan exists but did not succeed' do
      let(:scanners) { %w[sast] }

      let_it_be(:pipeline_with_failed_scan) do
        create(:ee_ci_pipeline, :success, project: project,
          ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
      end

      let_it_be(:failed_scan_build) do
        create(:ci_build, :canceled, name: 'sast_1', pipeline: pipeline_with_failed_scan,
          project: project).tap do |build|
          create(:ee_ci_job_artifact, :sast, job: build, project: project)
        end
      end

      let_it_be_with_reload(:failed_scan) do
        create(:security_scan, :job_failed, project: project, build: failed_scan_build, scan_type: 'sast')
      end

      let_it_be(:target_sast_scan) do
        create(:security_scan, :succeeded,
          project: project,
          pipeline: target_pipeline,
          scan_type: 'sast'
        )
      end

      let(:service) { described_class.new(merge_request: merge_request, pipeline: pipeline_with_failed_scan) }

      before do
        allow(pipeline_with_failed_scan).to receive(:can_store_security_reports?).and_return(true)
      end

      it_behaves_like 'does not update approvals_required'
      it_behaves_like 'triggers policy bot comment', true

      it_behaves_like 'persists error in violation details' do
        let(:expected_context) do
          { 'pipeline_ids' => [pipeline_with_failed_scan.id], 'target_pipeline_ids' => [target_pipeline.id] }
        end

        let(:expected_error) do
          {
            'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded],
            'missing_scans' => ['sast']
          }
        end
      end

      it 'logs the error' do
        allow(::Gitlab::AppJsonLogger).to receive(:info)

        expect(::Gitlab::AppJsonLogger)
          .to receive(:info).once.ordered
          .with(a_hash_including(
            event: 'update_approvals',
            message: 'Evaluating scan_finding rules from approval policies'
          )).and_call_original

        expect(::Gitlab::AppJsonLogger)
          .to receive(:info).once.ordered
          .with(a_hash_including(
            event: 'update_approvals',
            reason: 'Security scan did not complete successfully',
            missing_scans: ['sast']
          )).and_call_original

        execute
      end

      context 'with fail_open policy' do
        before do
          scan_result_policy_read.update!(fallback_behavior: { fail: "open" })
          sp = scan_result_policy_read.approval_policy_rule&.security_policy&.reload
          sp&.update_column(:content,
            sp.content.deep_stringify_keys.merge('fallback_behavior' => { 'fail' => 'open' }))
        end

        it 'does not block the rule' do
          expect(::Gitlab::AppJsonLogger).not_to receive(:info).with(
            hash_including(reason: 'Security scan did not complete successfully')
          )

          execute
        end

        it 'creates a violation as warning' do
          execute

          expect(last_violation).to be_warn
        end
      end

      context 'when approval rule has no approval_policy_source and a scan did not succeed' do
        before do
          report_approver_rule.update!(scan_result_policy_read: nil, approval_policy_rule: nil)
        end

        it 'evaluates without error' do
          expect { execute }.not_to raise_error
        end
      end

      context 'with fallback_behavior divergent between approval_policy_rule and scan_result_policy_read' do
        include_context 'with approval rule backed by approval_policy_rule'
        include_context 'with divergent fallback_behavior across approval_policy_source'

        let(:approval_policy_source_read) { scan_result_policy_read }
        let(:approval_policy_source_rule) { report_approver_rule }
        let(:approval_policy_rule_trait) { :scan_finding }

        it 'does not block the rule (approval_policy_rule says fail_open)' do
          expect(::Gitlab::AppJsonLogger).not_to receive(:info).with(
            hash_including(reason: 'Security scan did not complete successfully')
          )

          execute
        end
      end

      context 'when approval rule has no approval_policy_source' do
        before do
          report_approver_rule.update!(scan_result_policy_read: nil, approval_policy_rule: nil)
        end

        it 'evaluates without error and does not block' do
          expect { execute }.not_to raise_error
        end
      end

      context 'when multiple scanners: one succeeded, one canceled' do
        let(:scanners) { %w[sast dependency_scanning] }

        let_it_be(:succeeded_ds_scan_on_same_pipeline) do
          ds_build = create(:ci_build, :success, name: 'ds_on_canceled', pipeline: pipeline_with_failed_scan,
            project: project)
          create(:security_scan, :succeeded, project: project, build: ds_build,
            scan_type: 'dependency_scanning')
        end

        it_behaves_like 'persists error in violation details' do
          let(:expected_context) do
            { 'pipeline_ids' => [pipeline_with_failed_scan.id], 'target_pipeline_ids' => [target_pipeline.id] }
          end

          let(:expected_error) do
            {
              'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded],
              'missing_scans' => ['sast']
            }
          end
        end
      end

      context 'when scan has report_error status' do
        # Verify we catch all non-succeeded statuses, not just job_failed from canceled builds.
        # report_error occurs when the build completed but the security report could not be parsed.
        before do
          failed_scan.update!(status: Security::Scan.statuses[:report_error])
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when the failed scan was retried and the retry also failed without an artifact' do
        before do
          Ci::Build.find(failed_scan_build.id).update!(retried: true)
          failed_scan.update!(latest: false)
          create(:ci_build, :failed, name: 'sast_1', pipeline: pipeline_with_failed_scan, project: project,
            options: { artifacts: { reports: { sast: 'gl-sast-report.json' } } })
        end

        it 'still blocks with scan_not_succeeded (fails closed)' do
          execute

          expect(last_violation.violation_data['errors'])
            .to include(a_hash_including('error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded]))
          expect(report_approver_rule.reload.approvals_required).to eq(2)
        end
      end

      context 'when scan was retried and succeeded' do
        before do
          failed_scan.update!(latest: false)
        end

        let_it_be(:retried_succeeded_scan) do
          succeeded_build = create(:ci_build, :success, name: 'sast_retry', pipeline: pipeline_with_failed_scan,
            project: project)
          create(:security_scan, :succeeded, project: project, build: succeeded_build, scan_type: 'sast')
        end

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'when another scan of the same type succeeded in the pipeline' do
        let_it_be(:healthy_scan) do
          healthy_build = create(:ci_build, :success, name: 'sast_healthy', pipeline: pipeline_with_failed_scan,
            project: project)
          create(:security_scan, :succeeded, project: project, build: healthy_build, scan_type: 'sast')
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when the scan was purged' do
        before do
          failed_scan.update!(status: Security::Scan.statuses[:purged])
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true

        it_behaves_like 'persists error in violation details' do
          let(:expected_context) do
            { 'pipeline_ids' => [pipeline_with_failed_scan.id], 'target_pipeline_ids' => [target_pipeline.id] }
          end

          let(:expected_error) do
            {
              'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_results_unavailable],
              'missing_scans' => ['sast']
            }
          end
        end

        context 'and the purged scan is SARIF' do
          before do
            failed_scan.update!(scan_type: 'sarif')
          end

          it 'blocks with scan_results_unavailable' do
            execute

            expect(last_violation.violation_data['errors'])
              .to contain_exactly(a_hash_including(
                'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_results_unavailable]
              ))
          end
        end

        context 'and another scan of the same type failed' do
          let_it_be(:other_failed_scan) do
            other_build = create(:ci_build, :failed, name: 'sast_other', pipeline: pipeline_with_failed_scan,
              project: project)
            create(:security_scan, :job_failed, project: project, build: other_build, scan_type: 'sast')
          end

          it 'blocks with scan_not_succeeded' do
            execute

            expect(last_violation.violation_data['errors'])
              .to contain_exactly(a_hash_including(
                'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded]
              ))
          end
        end

        context 'and a scan of the same type succeeded in a related pipeline' do
          let_it_be(:related_pipeline_scan) do
            related_pipeline = create(:ee_ci_pipeline, :success, project: project, source: :schedule,
              ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
            create(:security_scan, :succeeded, project: project, pipeline: related_pipeline, scan_type: 'sast')
          end

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
        end

        context 'and only a scan of a different type succeeded in a related pipeline' do
          let_it_be(:related_pipeline_scan) do
            related_pipeline = create(:ee_ci_pipeline, :success, project: project, source: :schedule,
              ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
            create(:security_scan, :succeeded, project: project, pipeline: related_pipeline,
              scan_type: 'dependency_scanning')
          end

          it_behaves_like 'does not update approvals_required'
          it_behaves_like 'triggers policy bot comment', true
        end
      end

      context 'when the merge request head pipeline is a sibling of the pipeline with the failed scan' do
        let_it_be(:head_pipeline) do
          create(:ee_ci_pipeline, :success, project: project, source: :schedule,
            ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
        end

        before do
          merge_request.update!(head_pipeline: head_pipeline)
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true

        context 'and a scan of the same type succeeded in the head pipeline' do
          before do
            create(:security_scan, :succeeded, project: project, pipeline: head_pipeline, scan_type: 'sast')
          end

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
        end

        context 'and the sibling scan was purged' do
          before do
            failed_scan.update!(status: Security::Scan.statuses[:purged])
          end

          it 'blocks with scan_results_unavailable' do
            execute

            expect(last_violation.violation_data['errors'])
              .to contain_exactly(a_hash_including(
                'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_results_unavailable]
              ))
          end
        end
      end

      context 'when the failed scan is in the head pipeline and a scan of the same type succeeded in a sibling' do
        let_it_be(:sibling_pipeline_scan) do
          sibling_pipeline = create(:ee_ci_pipeline, :success, project: project, source: :schedule,
            ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
          create(:security_scan, :succeeded, project: project, pipeline: sibling_pipeline, scan_type: 'sast')
        end

        before do
          merge_request.update!(head_pipeline: pipeline_with_failed_scan)
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when the head pipeline is a merged results pipeline and a branch pipeline has the failed scan' do
        let_it_be(:merged_results_pipeline) do
          create(:ee_ci_pipeline, :success, :merged_result_pipeline, project: project, merge_request: merge_request,
            source_sha: merge_request.diff_head_sha)
        end

        before do
          create(:security_scan, :succeeded, project: project, pipeline: merged_results_pipeline, scan_type: 'sast')
          merge_request.update!(head_pipeline: merged_results_pipeline)
          allow(merged_results_pipeline).to receive(:can_store_security_reports?).and_return(true)
        end

        it 'reaches the same outcome whichever pipeline is evaluated' do
          outcomes = { merged_results: merged_results_pipeline, branch: pipeline_with_failed_scan }
            .transform_values do |evaluated|
              report_approver_rule.update!(approvals_required: approvals_required)
              described_class.new(merge_request: merge_request, pipeline: evaluated).execute
              report_approver_rule.reload.approvals_required
            end

          expect(outcomes).to eq(merged_results: 0, branch: 0)
        end
      end

      context 'when a failed SARIF scan exists' do
        before do
          failed_scan.update!(scan_type: 'sarif', status: Security::Scan.statuses[:report_error])
        end

        %w[sast dependency_scanning secret_detection].each do |scanner|
          context "and the rule requires #{scanner}" do
            let(:scanners) { [scanner] }

            it 'blocks with scan_not_succeeded' do
              execute

              expect(last_violation.violation_data['errors'])
                .to include(a_hash_including('error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded]))
            end
          end
        end

        context 'and the rule requires an unrelated scanner' do
          let(:scanners) { %w[container_scanning] }

          it 'does not report scan_not_succeeded' do
            execute

            expect(last_violation&.violation_data&.dig('errors').to_a)
              .not_to include(a_hash_including('error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded]))
          end
        end
      end

      context 'when the source pipeline is still running' do
        # Regression test for https://gitlab.com/gitlab-org/gitlab/-/issues/607426
        # A scan still in a non-terminal status (created/preparing) while the pipeline is
        # running must not be treated as "not succeeded".
        let_it_be(:running_pipeline_with_scan) do
          create(:ee_ci_pipeline, :running, project: project,
            ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
        end

        subject(:execute_with_running_pipeline) do
          described_class.new(merge_request: merge_request, pipeline: running_pipeline_with_scan).execute
        end

        before do
          build = create(:ci_build, :running, name: 'sast_running', pipeline: running_pipeline_with_scan,
            project: project)
          create(:security_scan, project: project, build: build, scan_type: 'sast',
            status: Security::Scan.statuses[:created])
          allow(running_pipeline_with_scan).to receive(:can_store_security_reports?).and_return(true)
        end

        it 'does not report a scan_not_succeeded error' do
          execute_with_running_pipeline

          expect(merge_request.scan_result_policy_violations.last&.violation_data&.dig('errors')).to be_blank
        end

        it 'does not block the approval rule' do
          execute_with_running_pipeline

          expect(report_approver_rule.reload.approvals_required).to eq(0)
        end
      end
    end

    context 'when a required scanner CI job failed and produced no artifact' do
      # Reproduces issue 604648: dependency_scanning job fails with allow_failure (no report artifact,
      # so no Security::Scan row) while another scanner succeeds. The failed scanner is also absent from
      # the target branch, so enforce_scans_presence! (:scan_removed) does not fire.
      let(:scanners) { %w[dependency_scanning] }

      let_it_be(:failed_job_pipeline) do
        create(:ee_ci_pipeline, :success, project: project,
          ref: merge_request.source_branch, sha: merge_request.diff_head_sha)
      end

      # A succeeding scanner with a report makes the pipeline "enforceable", so
      # UnenforceablePolicyRulesNotificationService defers to this service.
      let_it_be(:succeeded_build) do
        create(:ci_build, :success, name: 'secret_detection_1', pipeline: failed_job_pipeline, project: project)
      end

      let_it_be(:succeeded_scan) do
        create(:security_scan, :succeeded, project: project, build: succeeded_build, scan_type: 'secret_detection')
      end

      # dependency_scanning job failed (allow_failure keeps the pipeline green) and produced no artifact,
      # so no Security::Scan row exists. It is detected from its CI config reports declaration.
      let_it_be_with_reload(:failed_ds_build) do
        create(:ci_build, :failed, name: 'gemnasium-dependency_scanning', allow_failure: true,
          pipeline: failed_job_pipeline, project: project,
          options: { artifacts: { reports: { dependency_scanning: 'gl-dependency-scanning-report.json' } } })
      end

      let(:service) { described_class.new(merge_request: merge_request, pipeline: failed_job_pipeline) }

      before do
        allow(failed_job_pipeline).to receive(:can_store_security_reports?).and_return(true)
        # The failed scanner never succeeded on the target branch either.
        Security::Scan.where(pipeline: target_pipeline, scan_type: 'dependency_scanning').delete_all
      end

      it_behaves_like 'does not update approvals_required'
      it_behaves_like 'triggers policy bot comment', true

      it_behaves_like 'persists error in violation details' do
        let(:expected_context) do
          { 'pipeline_ids' => [failed_job_pipeline.id], 'target_pipeline_ids' => [target_pipeline.id] }
        end

        let(:expected_error) do
          {
            'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded],
            'missing_scans' => ['dependency_scanning']
          }
        end
      end

      context 'with fail_open policy' do
        before do
          scan_result_policy_read.update!(fallback_behavior: { fail: "open" })
          sp = scan_result_policy_read.approval_policy_rule&.security_policy&.reload
          sp&.update_column(:content,
            sp.content.deep_stringify_keys.merge('fallback_behavior' => { 'fail' => 'open' }))
        end

        it 'does not block the rule' do
          expect(::Gitlab::AppJsonLogger).not_to receive(:info).with(
            hash_including(reason: 'Security scan job did not succeed and produced no report')
          )

          execute
        end

        it 'creates a violation as warning' do
          execute

          expect(last_violation).to be_warn
        end
      end

      context 'when the failed scanner is not listed in the rule' do
        let(:scanners) { %w[sast] }

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'when the rule specifies no scanners (defaults to all supported)' do
        let(:scanners) { [] }

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when several required scanners have unsuccessful jobs' do
        let(:scanners) { %w[dependency_scanning sast] }

        let_it_be(:failed_sast_build) do
          create(:ci_build, :canceled, name: 'semgrep-sast', pipeline: failed_job_pipeline, project: project,
            options: { artifacts: { reports: { sast: 'gl-sast-report.json' } } })
        end

        it_behaves_like 'does not update approvals_required'

        it_behaves_like 'persists error in violation details' do
          let(:expected_context) do
            { 'pipeline_ids' => [failed_job_pipeline.id], 'target_pipeline_ids' => [target_pipeline.id] }
          end

          let(:expected_error) do
            {
              'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_not_succeeded],
              'missing_scans' => %w[sast dependency_scanning]
            }
          end
        end
      end

      context 'when the job was retried and the retry succeeded' do
        # `.latest` must ignore the superseded failed attempt, otherwise a green retry keeps blocking.
        before do
          failed_ds_build.update!(retried: true)
          create(:ci_build, :success, name: 'gemnasium-dependency_scanning', pipeline: failed_job_pipeline,
            project: project,
            options: { artifacts: { reports: { dependency_scanning: 'gl-dependency-scanning-report.json' } } })
        end

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      describe 'job status handling' do
        # Non-terminal statuses must not block a scan that is still in progress, and manual/skipped
        # jobs are a configuration choice rather than a scan that ran without producing a verdict.
        where(:job_status, :expected_approvals_required) do
          :failed    | 2
          :canceled  | 2
          :canceling | 2
          :running   | 0
          :pending   | 0
          :created   | 0
          :manual    | 0
          :skipped   | 0
        end

        with_them do
          before do
            failed_ds_build.update!(status: job_status.to_s)
          end

          it 'blocks only when the job terminated without succeeding' do
            execute

            expect(report_approver_rule.reload.approvals_required).to eq(expected_approvals_required)
          end
        end
      end
    end
  end
end
