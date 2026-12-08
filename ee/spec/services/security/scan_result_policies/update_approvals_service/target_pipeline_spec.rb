# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  describe '#execute' do
    include_context 'with update approvals service execute setup'

    context 'when target pipeline is nil' do
      let_it_be_with_refind(:merge_request) do
        create(:merge_request, source_project: project, target_project: project,
          source_branch: 'feature', target_branch: 'target-branch')
      end

      it_behaves_like 'does not update approvals_required'
      it_behaves_like 'triggers policy bot comment', true
      it_behaves_like 'persists violation details' do
        let(:expected_context) { { 'pipeline_ids' => [pipeline.id], 'target_pipeline_ids' => [] } }
        let(:expected_violations) { { 'newly_detected' => array_including(uuids) } }
      end

      it 'logs information about the missing scans' do
        allow(::Gitlab::AppJsonLogger).to receive(:info)

        expect(::Gitlab::AppJsonLogger)
          .to receive(:info).with(a_hash_including(event: 'update_approvals')).at_least(:once)
        expect(::Gitlab::AppJsonLogger)
          .to receive(:info)
          .with(
            workflow: 'approval_policy_evaluation',
            event: 'approval_policy_missing_target_scan',
            merge_request_id: merge_request.id,
            merge_request_iid: merge_request.iid,
            message: 'Enforced scanner missing on target branch',
            missing_scanners: %w[dependency_scanning],
            project_path: project.full_path,
            target_pipeline_id: nil,
            target_pipeline_status: nil,
            source_pipeline_scans: %w[dependency_scanning],
            target_pipeline_scans: []
          )

        execute
      end

      context 'with missing scan in the source pipeline' do
        before do
          report_approver_rule.update!(scanners: %i[container_scanning])
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true

        it_behaves_like 'persists error in violation details' do
          let(:expected_context) { { 'pipeline_ids' => [pipeline.id], 'target_pipeline_ids' => [] } }
          let(:expected_error) do
            {
              'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_removed],
              'missing_scans' => ['container_scanning']
            }
          end
        end

        context 'when the source pipeline is still running' do
          # Regression test for https://gitlab.com/gitlab-org/gitlab/-/issues/607426
          # Evaluation triggered while other scan jobs still run must not record a transient
          # SCAN_REMOVED error until the pipeline is in a terminal state.
          let_it_be(:running_pipeline) do
            create(:ee_ci_pipeline, :running, project: project, ref: merge_request.source_branch,
              sha: merge_request.diff_head_sha)
          end

          subject(:execute_with_running_pipeline) do
            described_class.new(merge_request: merge_request, pipeline: running_pipeline).execute
          end

          it 'does not report a scan_removed error' do
            execute_with_running_pipeline

            expect(merge_request.scan_result_policy_violations.last&.violation_data&.dig('errors')).to be_blank
          end

          it 'does not block the approval rule' do
            execute_with_running_pipeline

            expect(report_approver_rule.reload.approvals_required).to eq(0)
          end
        end
      end
    end

    context 'with merged results pipeline' do
      let_it_be(:merge_base_pipeline) do
        create(
          :ee_ci_pipeline,
          :success,
          :with_dependency_scanning_report,
          merge_request: merge_request,
          project: project,
          ref: merge_request.target_branch,
          sha: Digest::SHA256.hexdigest('target commit'))
      end

      let_it_be(:merged_results_pipeline) do
        create(:ee_ci_pipeline,
          :success,
          source: :merge_request_event,
          merge_request: merge_request,
          project: project,
          source_sha: merge_request.diff_head_sha,
          target_sha: merge_base_pipeline.sha,
          ref: merge_request.merge_ref_path,
          sha: Digest::SHA256.hexdigest('merge commit'))
      end

      let_it_be(:merge_base_pipeline_scan) do
        create(:security_scan, :succeeded, project: project, pipeline: merge_base_pipeline,
          scan_type: 'dependency_scanning')
      end

      let!(:merge_base_pipeline_finding) do
        create(:security_finding, scan: merge_base_pipeline_scan, severity: 'high', scanner: scanner,
          uuid: existing_uuid)
      end

      let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
      let(:vulnerabilities_allowed) { uuids.count - 1 }
      let(:existing_uuid) { uuids.first }

      before do
        merge_request.update_head_pipeline
      end

      context 'when there are no violated approval rules' do
        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'when there are violated approval rules' do
        let(:existing_uuid) { SecureRandom.uuid }

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true

        context 'when no common ancestor pipeline has security reports' do
          before do
            merge_base_pipeline_scan.delete
          end

          it_behaves_like 'does not update approvals_required'
          it_behaves_like 'triggers policy bot comment', true
        end
      end
    end

    context 'when there is no target pipeline with the common ancestor' do
      let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
      let(:vulnerabilities_allowed) { uuids.count - 1 }

      before do
        target_pipeline.delete
      end

      context 'with a fallback target branch pipeline' do
        let_it_be(:latest_target_branch_pipeline) do
          create(
            :ee_ci_pipeline,
            :success,
            merge_request: merge_request,
            project: project,
            ref: merge_request.target_branch,
            sha: merge_request.diff_base_sha)
        end

        let_it_be(:diff_start_sha_pipeline_scan) do
          create(:security_scan, :succeeded, project: project, pipeline: latest_target_branch_pipeline,
            scan_type: 'dependency_scanning')
        end

        let!(:diff_start_sha_pipeline_finding) do
          create(:security_finding, scan: diff_start_sha_pipeline_scan, severity: 'high', scanner: scanner,
            uuid: existing_uuid)
        end

        context 'when there are no violated approval rules' do
          let(:existing_uuid) { uuids.first }

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
        end

        context 'when there are violated approval rules' do
          let(:existing_uuid) { SecureRandom.uuid }

          it_behaves_like 'does not update approvals_required'
          it_behaves_like 'triggers policy bot comment', true
        end
      end

      context 'with a target pipeline matching diff_start_sha' do
        let_it_be(:diff_start_sha_target_pipeline) do
          create(
            :ee_ci_pipeline,
            :success,
            :with_sast_report,
            merge_request: merge_request,
            project: project,
            ref: merge_request.target_branch,
            merge_requests_as_head_pipeline: [merge_request],
            sha: merge_request.diff_start_sha)
        end

        # Created to ensure we compare with diff_start_sha and not with a fallback pipeline for the target branch
        let_it_be(:latest_target_branch_pipeline) do
          create(
            :ee_ci_pipeline,
            :success,
            merge_request: merge_request,
            project: project,
            ref: merge_request.target_branch,
            sha: merge_request.diff_base_sha)
        end

        let_it_be(:diff_start_sha_pipeline_scan) do
          create(:security_scan, :succeeded, project: project, pipeline: diff_start_sha_target_pipeline,
            scan_type: 'dependency_scanning')
        end

        let!(:diff_start_sha_pipeline_finding) do
          create(:security_finding, scan: diff_start_sha_pipeline_scan, severity: 'high', scanner: scanner,
            uuid: existing_uuid)
        end

        context 'when there are no violated approval rules' do
          let(:existing_uuid) { uuids.first }

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
        end

        context 'when there are violated approval rules' do
          let(:existing_uuid) { SecureRandom.uuid }

          it_behaves_like 'does not update approvals_required'
          it_behaves_like 'triggers policy bot comment', true
        end
      end
    end

    context 'when a newer target branch pipeline from the same source has no reports' do
      let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }

      before_all do
        uuids.each do |uuid|
          create(:security_finding, scan: target_scan, scanner: scanner, severity: 'high', uuid: uuid)
        end
      end

      before do
        create(:ee_ci_pipeline, :success, project: project, source: target_pipeline.source,
          ref: merge_request.target_branch, sha: target_pipeline.sha)
      end

      it_behaves_like 'sets approvals_required to 0'

      context 'when the selected target pipeline ran a scanner the source pipeline did not' do
        let(:scanners) { %w[dependency_scanning sast] }
        let(:vulnerabilities_allowed) { 100 }

        before_all do
          create(:security_scan, :succeeded, project: project, pipeline: target_pipeline, scan_type: 'sast')
        end

        it 'requires approval for the missing scan' do
          expect { execute }.not_to change { report_approver_rule.reload.approvals_required }
          expect(last_violation.violation_data['errors']).to contain_exactly(
            'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_removed], 'missing_scans' => ['sast'])
        end
      end
    end

    context 'with multiple pipeline' do
      let_it_be(:related_uuids) { Array.new(5) { SecureRandom.uuid } }
      let_it_be(:related_source_pipeline) do
        create(:ee_ci_pipeline, :success,
          project: project,
          source: :schedule,
          ref: merge_request.source_branch,
          sha: pipeline.sha
        )
      end

      let_it_be(:related_target_pipeline) do
        create(:ee_ci_pipeline, :success,
          project: project,
          source: :schedule,
          ref: merge_request.target_branch,
          sha: target_pipeline.sha
        )
      end

      let_it_be(:related_pipeline_scan) do
        create(:security_scan, :succeeded,
          project: project,
          pipeline: related_source_pipeline,
          scan_type: 'dependency_scanning'
        )
      end

      let_it_be(:related_target_scan) do
        create(:security_scan, :succeeded,
          project: project,
          pipeline: related_target_pipeline,
          scan_type: 'dependency_scanning'
        )
      end

      context 'when findings in the main pipeline violate the policy' do
        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when no pipeline can store security reports' do
        before do
          allow(pipeline).to receive(:can_store_security_reports?).and_return(false)
          allow(service).to receive(:related_pipeline_with_security_reports_exists?).and_return(false)
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'does not trigger policy bot comment'

        it 'logs a message' do
          expect(::Gitlab::AppJsonLogger).to receive(:info).with(a_hash_including(
            workflow: 'approval_policy_evaluation',
            event: 'update_approvals',
            message: 'No security reports found for the pipeline'))

          execute
        end
      end

      context 'when findings in the main pipeline do not violate the policy' do
        let(:severity_levels) { %w[medium] }

        context 'without findings in the related pipelines' do
          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false

          context 'when main pipeline cannot store security reports and a related pipeline can' do
            before do
              allow(pipeline).to receive(:can_store_security_reports?).and_return(false)
              allow(service).to receive(:related_pipeline_with_security_reports_exists?).and_return(true)
            end

            it_behaves_like 'sets approvals_required to 0'
            it_behaves_like 'triggers policy bot comment', false
          end
        end

        context 'with findings in the related pipelines violating the policy' do
          before_all do
            related_uuids.each do |uuid|
              create(:security_finding, scan: related_pipeline_scan, scanner: scanner, severity: 'medium', uuid: uuid)
              create(:security_finding, scan: related_target_scan, scanner: scanner, severity: 'medium', uuid: uuid)

              vulnerability = create(:vulnerability, project: project)
              create(:vulnerabilities_finding, project: project, uuid: uuid, vulnerability: vulnerability)
            end
          end

          it_behaves_like 'does not update approvals_required'
          it_behaves_like 'triggers policy bot comment', true

          context 'when main pipeline cannot store security reports and a related pipeline can' do
            before do
              allow(pipeline).to receive(:can_store_security_reports?).and_return(false)
              allow(service).to receive(:related_pipeline_with_security_reports_exists?).and_return(true)
            end

            it_behaves_like 'does not update approvals_required'
            it_behaves_like 'triggers policy bot comment', true
          end

          context 'when security scan is removed in related pipeline' do
            let_it_be(:pipeline) do
              create(:ee_ci_pipeline, :success,
                project: project,
                ref: merge_request.source_branch
              )
            end

            it_behaves_like 'does not update approvals_required'
            it_behaves_like 'triggers policy bot comment', true
          end
        end
      end
    end
  end
end
