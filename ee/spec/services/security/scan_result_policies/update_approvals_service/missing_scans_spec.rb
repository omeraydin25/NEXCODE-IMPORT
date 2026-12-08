# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  describe '#execute' do
    include_context 'with update approvals service execute setup'

    context 'when security scan is removed in current pipeline' do
      let_it_be(:pipeline) { create(:ee_ci_pipeline, :success, project: project, ref: merge_request.source_branch) }
      let_it_be(:cs_build) do
        create(:ci_build, :success, name: 'cs_1', pipeline: pipeline, project: project)
      end

      let_it_be(:pipeline_scan) do
        create(:security_scan, :succeeded, project: project, build: cs_build, scan_type: 'container_scanning')
      end

      let_it_be(:scan_artifact) do
        create(:ee_ci_job_artifact, :container_scanning, job: cs_build, project: project)
      end

      context 'when approval rule scanners is empty' do
        let(:scanners) { [] }

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when scan type matches the approval rule scanners' do
        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true

        it 'logs update' do
          allow(::Gitlab::AppJsonLogger).to receive(:info)

          expect(::Gitlab::AppJsonLogger)
            .to receive(:info).once.ordered
            .with(
              workflow: 'approval_policy_evaluation',
              event: 'update_approvals',
              merge_request_id: merge_request.id,
              merge_request_iid: merge_request.iid,
              message: 'Evaluating scan_finding rules from approval policies',
              pipeline_ids: [pipeline.id],
              project_path: project.full_path
            ).and_call_original

          expect(::Gitlab::AppJsonLogger)
            .to receive(:info).once.ordered
            .with(
              workflow: 'approval_policy_evaluation',
              event: 'update_approvals',
              approval_rule_id: report_approver_rule.id,
              approval_rule_name: report_approver_rule.name,
              message: 'Updating MR approval rule',
              merge_request_id: merge_request.id,
              merge_request_iid: merge_request.iid,
              reason: 'Scanner removed by MR',
              missing_scans: ['dependency_scanning'],
              source_pipeline_scans: ['container_scanning'],
              target_pipeline_scans: ['dependency_scanning'],
              pipeline_ids: [pipeline.id],
              target_pipeline_ids: [target_pipeline.id],
              project_path: project.full_path
            ).and_call_original

          execute
        end

        it_behaves_like 'persists error in violation details' do
          let(:expected_error) do
            {
              'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_removed],
              'missing_scans' => ['dependency_scanning']
            }
          end
        end

        context 'when the missing scan report is uploaded but its scan is not stored yet' do
          let(:report_type) { :dependency_scanning }
          let(:report_job_reports) { { dependency_scanning: 'gl-dependency-scanning-report.json' } }
          let(:violation_status) { :running }
          let!(:violation) do
            next unless violation_status

            create(:scan_result_policy_violation,
              project: project, merge_request: merge_request, scan_result_policy_read: scan_result_policy_read,
              approval_policy_rule: scan_result_policy_read.approval_policy_rule, status: violation_status)
          end

          before do
            ds_build = create(:ci_build, :success, name: 'ds_1', pipeline: pipeline, project: project,
              options: { artifacts: { reports: report_job_reports } })
            create(:ee_ci_job_artifact, report_type, job: ds_build, project: project)
          end

          it 'logs the deferred evaluation', :aggregate_failures do
            allow(::Gitlab::AppJsonLogger).to receive(:info)

            execute

            expect(::Gitlab::AppJsonLogger).to have_received(:info).with(a_hash_including(
              message: 'Deferring scan presence check until security scans are stored',
              approval_rule_id: report_approver_rule.id,
              pending_scans: ['dependency_scanning']
            ))
            expect(::Gitlab::AppJsonLogger)
              .not_to have_received(:info).with(a_hash_including(reason: 'Scanner removed by MR'))
          end

          shared_examples 'records the removed scanner' do
            it 'records the removed scanner', :aggregate_failures do
              execute

              expect(violation.reload).to be_failed
              expect(violation.violation_data['errors']).to include(a_hash_including(
                'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_removed]
              ))
            end
          end

          where(:report_type) { %i[dependency_scanning cyclonedx sarif] }

          with_them do
            it 'keeps the violation running' do
              execute

              expect(violation.reload).to be_running
            end
          end

          context 'when the missing scan type is not inferred from SARIF' do
            let(:scanners) { %w[dast] }
            let(:report_type) { :dast }
            let(:report_job_reports) { { dast: 'gl-dast-report.json' } }

            before do
              create(:security_scan, :succeeded, project: project, pipeline: target_pipeline, scan_type: 'dast')
            end

            it 'keeps the violation running' do
              execute

              expect(violation.reload).to be_running
            end
          end

          context 'when no report was uploaded for the missing scan type' do
            let(:report_type) { :container_scanning }

            it_behaves_like 'records the removed scanner'
          end

          context 'when the only SBOM was uploaded by a container scanning job' do
            let(:report_type) { :cyclonedx }
            let(:report_job_reports) do
              { container_scanning: 'gl-container-scanning-report.json', cyclonedx: '**/gl-sbom-*.cdx.json' }
            end

            it_behaves_like 'records the removed scanner'
          end

          context 'when the rule already has a verdict' do
            let(:violation_status) { :failed }

            it_behaves_like 'records the removed scanner'
          end

          context 'when the rule passed on an earlier pipeline' do
            let(:violation_status) { nil }

            it 'records the removed scanner', :aggregate_failures do
              execute

              expect(last_violation).to be_failed
              expect(last_violation.violation_data['errors']).to include(a_hash_including(
                'error' => Security::ScanResultPolicyViolation::ERRORS[:scan_removed]
              ))
            end
          end

          context 'when policy fails open' do
            before do
              scan_result_policy_read.update!(fallback_behavior: { fail: 'open' })
              sp = report_approver_rule.approval_policy_rule.security_policy.reload
              sp.update_column(:content,
                sp.content.deep_stringify_keys.merge('fallback_behavior' => { 'fail' => 'open' }))
            end

            it 'evaluates the rule as before' do
              execute

              expect(violation.reload).to be_warn
            end
          end
        end

        context 'when policy fails open' do
          before do
            report_approver_rule.scan_result_policy_read.update!(fallback_behavior: { fail: "open" })
            sp = report_approver_rule.approval_policy_rule&.security_policy&.reload
            sp&.update_column(:content,
              sp.content.deep_stringify_keys.merge('fallback_behavior' => { 'fail' => 'open' }))
          end

          it 'does not block the rule' do
            expect(::Gitlab::AppJsonLogger).not_to receive(:info).with(hash_including(reason: 'Scanner removed by MR'))

            execute
          end

          it 'creates a violation as warning' do
            execute

            expect(last_violation).to be_warn
          end
        end

        context 'when there are active scan execution policies' do
          let(:policy_yaml) { build(:orchestration_policy_yaml, scan_execution_policy: [scan_execution_policy]) }
          let_it_be(:security_orchestration_policy_configuration) do
            create(:security_orchestration_policy_configuration, project: project)
          end

          let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
          let(:unblock_enabled) { true }
          let(:scan_execution_policy) do
            build(:scan_execution_policy,
              rules: [{ type: 'pipeline', branch_type: 'all' }],
              actions: [{ scan: 'dependency_scanning' }])
          end

          before do
            scan_result_policy_read.update!(policy_tuning: { unblock_rules_using_execution_policies: unblock_enabled })
            sp = report_approver_rule.approval_policy_rule&.security_policy&.reload
            sp&.update_column(:content, sp.content.deep_stringify_keys.merge(
              'policy_tuning' => { 'unblock_rules_using_execution_policies' => unblock_enabled }))
            allow_next_instance_of(Repository) do |repository|
              allow(repository).to receive(:blob_data_at).and_return(policy_yaml)
            end
          end

          it_behaves_like 'sets approvals_required to 0'

          context 'when the missing scan report is uploaded but its scan is not stored yet' do
            before do
              create(:scan_result_policy_violation,
                project: project, merge_request: merge_request, scan_result_policy_read: scan_result_policy_read,
                approval_policy_rule: scan_result_policy_read.approval_policy_rule, status: :running)
              ds_build = create(:ci_build, :success, name: 'ds_1', pipeline: pipeline, project: project,
                options: { artifacts: { reports: { dependency_scanning: 'gl-dependency-scanning-report.json' } } })
              create(:ee_ci_job_artifact, :dependency_scanning, job: ds_build, project: project)
            end

            it_behaves_like 'sets approvals_required to 0'
          end

          context 'when toggle "unblock_rules_using_execution_policies" is disabled' do
            let(:unblock_enabled) { false }

            it_behaves_like 'does not update approvals_required'
          end

          context 'when rule is not excludable' do
            let(:vulnerability_states) { %w[new_needs_triage detected] }

            it_behaves_like 'does not update approvals_required'
          end

          context 'when policy is not applicable for the source branch' do
            let(:scan_execution_policy) do
              build(:scan_execution_policy,
                rules: [{ type: 'pipeline', branches: %w[other] }],
                actions: [{ scan: 'dependency_scanning' }])
            end

            it_behaves_like 'does not update approvals_required'
          end

          context 'when the scanner in scan execution policies does not match approval rule scanners' do
            let(:scan_execution_policy) { build(:scan_execution_policy, actions: [{ scan: 'container_scanning' }]) }

            it_behaves_like 'does not update approvals_required'
          end
        end
      end

      context 'when scan type does not match the approval rule scanners' do
        let(:scanners) { %w[container_scanning] }

        let_it_be(:target_scan_container_scanning) do
          create(:security_scan, :succeeded,
            project: project,
            pipeline: target_pipeline,
            scan_type: 'container_scanning'
          )
        end

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end
    end

    context 'when not all security scans are present in the target pipeline' do
      let(:scanners) { %w[dependency_scanning container_scanning] }
      let_it_be(:source_scan_container_scanning) do
        create(:security_scan, :succeeded,
          project: project,
          pipeline: pipeline,
          scan_type: 'container_scanning'
        )
      end

      it_behaves_like 'persists violation details' do
        let(:expected_violations) { { 'newly_detected' => array_including(uuids) } }
      end

      describe 'logging' do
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
              missing_scanners: %w[container_scanning],
              project_path: project.full_path,
              target_pipeline_id: target_pipeline.id,
              target_pipeline_status: 'success',
              source_pipeline_scans: %w[dependency_scanning container_scanning],
              target_pipeline_scans: %w[dependency_scanning]
            )

          execute
        end

        context 'when an alternative target pipeline could have been chosen using time_window' do
          let_it_be_with_refind(:time_window_pipeline) do
            create(:ee_ci_pipeline, :success, :with_dependency_scanning_report, project: project,
              ref: merge_request.target_branch,
              sha: 'previous-sha',
              created_at: target_pipeline.created_at - 5.minutes)
          end

          let_it_be(:time_window_pipeline_scan) do
            create(:security_scan, :succeeded, pipeline: time_window_pipeline, scan_type: 'dependency_scanning')
          end

          let_it_be_with_refind(:latest_target_pipeline_without_artifacts) do
            create(:ee_ci_pipeline, :skipped, project: project,
              ref: merge_request.target_branch, sha: merge_request.diff_base_sha)
          end

          before do
            # Ensure that target_pipeline previously created doesn't have security reports
            target_pipeline.builds.delete_all
          end

          it 'logs additional information' do
            allow(::Gitlab::AppJsonLogger).to receive(:info)

            expect(::Gitlab::AppJsonLogger)
              .to receive(:info).with(a_hash_including(event: 'update_approvals')).at_least(:once)
            expect(::Gitlab::AppJsonLogger)
              .to receive(:info).with(a_hash_including(event: 'approval_policy_pipeline_selection')).at_least(:once)
            expect(::Gitlab::AppJsonLogger)
              .to receive(:info)
              .with(a_hash_including(
                event: 'approval_policy_missing_target_scan',
                pipeline_within_time_window_id: time_window_pipeline.id,
                pipeline_within_time_window_status: 'success',
                pipeline_within_time_window_scans: %w[dependency_scanning]
              ))

            execute
          end
        end
      end
    end
  end
end
