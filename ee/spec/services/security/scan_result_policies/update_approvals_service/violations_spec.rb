# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  describe '#execute' do
    include_context 'with update approvals service execute setup'

    shared_examples_for 'persists all finding uuids in violation detail data' do
      let(:expected_newly_detected_uuids) { [] }
      let(:expected_previously_existing_uuids) { [] }

      it 'persists all finding uuids in violation detail data' do
        execute

        detail_records = last_violation.violation_details
        newly_detected_uuids = detail_records.newly_detected.pluck(:finding_uuid)
        previously_existing_uuids = detail_records.previously_existing.pluck(:finding_uuid)

        expect(newly_detected_uuids).to match_array(expected_newly_detected_uuids)
        expect(previously_existing_uuids).to match_array(expected_previously_existing_uuids)
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(dual_write_scan_result_policy_violation_details: false)
        end

        it 'still creates the violation' do
          expect { execute }.to change { merge_request.scan_result_policy_violations.count }.by(1)
        end

        it 'does not create violation detail rows' do
          expect { execute }.not_to change { Security::ScanResultPolicyViolationDetail.count }
        end
      end
    end

    it 'saves the evaluation for the pipeline' do
      expect_next_instance_of(Security::SecurityOrchestrationPolicies::PolicyRuleEvaluationService) do |evaluation|
        expect(evaluation).to receive(:save).with(pipeline: pipeline).and_call_original
      end

      execute
    end

    context 'without persisted policy' do
      let!(:report_approver_rule) { create(:report_approver_rule, :scan_finding, merge_request: merge_request) }

      it 'does not raise' do
        expect { execute }.not_to raise_error
      end
    end

    context 'when approval rules are empty' do
      let!(:report_approver_rule) { nil }

      it 'does not enqueue Security::GeneratePolicyViolationCommentWorker' do
        expect(Security::GeneratePolicyViolationCommentWorker).not_to receive(:perform_async)

        execute
      end
    end

    context 'when there are no violations and pipeline is manual' do
      let_it_be_with_refind(:pipeline) do
        create(:ee_ci_pipeline, :with_dependency_scanning_report,
          project: project,
          status: :manual,
          ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha)
      end

      before do
        create(:security_scan, :succeeded, project: project, pipeline: pipeline, scan_type: 'dependency_scanning')
      end

      it_behaves_like 'sets approvals_required to 0'
    end

    context 'when there are no violated approval rules' do
      let(:vulnerabilities_allowed) { 100 }

      it_behaves_like 'sets approvals_required to 0'
      it_behaves_like 'triggers policy bot comment', false
      it_behaves_like 'merge request without scan result violations'

      context 'when there are other scan_finding violations' do
        let_it_be_with_reload(:protected_branch) { create(:protected_branch, project: project, name: 'master') }
        let_it_be(:scan_result_policy_read_other_scan_finding) do
          create(:scan_result_policy_read, :with_approval_policy_rule, project: project)
        end

        let_it_be(:approval_project_rule_other) do
          create(:approval_project_rule, :scan_finding, project: project, approvals_required: 1,
            scan_result_policy_read: scan_result_policy_read_other_scan_finding,
            approval_policy_rule: scan_result_policy_read_other_scan_finding.approval_policy_rule,
            protected_branches: [protected_branch])
        end

        let_it_be(:approver_rule_other) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request, vulnerability_states: ['detected'],
            approval_project_rule: approval_project_rule_other, approvals_required: 1,
            scan_result_policy_read: scan_result_policy_read_other_scan_finding,
            approval_policy_rule: scan_result_policy_read_other_scan_finding.approval_policy_rule)
        end

        let_it_be_with_reload(:other_violation) do
          create(:scan_result_policy_violation, scan_result_policy_read: scan_result_policy_read_other_scan_finding,
            approval_policy_rule: scan_result_policy_read_other_scan_finding.approval_policy_rule,
            merge_request: merge_request)
        end

        it_behaves_like 'triggers policy bot comment', true

        context 'when there are other running violations' do
          before do
            create(:scan_result_policy_violation, merge_request: merge_request, status: :running)
          end

          it_behaves_like 'does not trigger policy bot comment'
        end
      end
    end

    context 'when there are no required approvals' do
      let(:approvals_required) { 0 }

      it_behaves_like 'triggers policy bot comment', true
      it_behaves_like 'persists violation details' do
        let(:expected_violations) { { 'newly_detected' => array_including(uuids) } }
      end
    end

    context 'when newly_detected findings exceed MAX_SCAN_FINDING_UUIDS' do
      let(:approvals_required) { 0 }
      let(:max_violations) { 2 }
      let(:extra_uuids) { Array.new(max_violations + 3) { SecureRandom.uuid } }

      before do
        stub_const('Security::ScanResultPolicyViolation::MAX_SCAN_FINDING_UUIDS', max_violations)
        stub_const('Security::ScanResultPolicyViolation::MAX_VIOLATIONS', max_violations - 1)

        extra_uuids.each do |uuid|
          create(:security_finding, scan: pipeline_scan, scanner: scanner, severity: 'high', uuid: uuid)
        end
      end

      it 'trims violation_data to MAX_SCAN_FINDING_UUIDS + 1 UUIDs' do
        execute

        newly_detected = last_violation.violation_data.dig('violations', 'scan_finding', 'uuids', 'newly_detected')
        expect(newly_detected.size).to eq(max_violations + 1)
      end

      context 'when feature flag store_more_policy_violation_finding_uuids is disabled' do
        before do
          stub_feature_flags(store_more_policy_violation_finding_uuids: false)
        end

        it 'trims violation_data to MAX_VIOLATIONS + 1 UUIDs' do
          execute

          newly_detected = last_violation.violation_data.dig('violations', 'scan_finding', 'uuids', 'newly_detected')
          expect(newly_detected.size).to eq(Security::ScanResultPolicyViolation::MAX_VIOLATIONS + 1)
        end
      end

      it 'does not include a previously_existing key when all findings are newly detected' do
        execute

        uuids_data = last_violation.violation_data.dig('violations', 'scan_finding', 'uuids')
        expect(uuids_data).not_to have_key('previously_existing')
        expect(uuids_data).to have_key('newly_detected')
      end

      it_behaves_like 'persists all finding uuids in violation detail data' do
        let(:expected_newly_detected_uuids) { uuids + extra_uuids }
      end
    end

    context 'when previously_existing findings exceed MAX_SCAN_FINDING_UUIDS' do
      let(:approvals_required) { 0 }
      let(:max_violations) { 2 }
      let(:vulnerability_states) { %w[detected new_needs_triage] }
      let(:extra_uuids) { Array.new(max_violations + 3) { SecureRandom.uuid } }

      before do
        stub_const('Security::ScanResultPolicyViolation::MAX_SCAN_FINDING_UUIDS', max_violations)
        stub_const('Security::ScanResultPolicyViolation::MAX_VIOLATIONS', max_violations - 1)

        all_uuids = uuids + extra_uuids
        all_uuids.each do |uuid|
          create(:security_finding, scan: target_scan, scanner: scanner, severity: 'high', uuid: uuid)
          vulnerability = create(:vulnerability, :detected, project: project)
          create(:vulnerabilities_finding, project: project, scanner: scanner, uuid: uuid,
            vulnerability: vulnerability)
        end

        extra_uuids.each do |uuid|
          create(:security_finding, scan: pipeline_scan, scanner: scanner, severity: 'high', uuid: uuid)
        end
      end

      it 'trims previously_existing in violation_data to MAX_SCAN_FINDING_UUIDS + 1 UUIDs' do
        execute

        previously_existing = last_violation.violation_data.dig(
          'violations', 'scan_finding', 'uuids', 'previously_existing'
        )
        expect(previously_existing.size).to eq(max_violations + 1)
      end

      it 'does not include a newly_detected key when all findings are previously existing' do
        execute

        uuids_data = last_violation.violation_data.dig('violations', 'scan_finding', 'uuids')
        expect(uuids_data).not_to have_key('newly_detected')
        expect(uuids_data).to have_key('previously_existing')
      end

      it_behaves_like 'persists all finding uuids in violation detail data' do
        let(:expected_previously_existing_uuids) { uuids + extra_uuids }
      end
    end

    context 'when targeting an unprotected branch' do
      let_it_be_with_reload(:protected_branch) { create(:protected_branch, project: project, name: 'master') }
      let!(:report_approver_project_rule) do
        create(:approval_project_rule, :scan_finding, project: project,
          approvals_required: approvals_required, scan_result_policy_read: scan_result_policy_read,
          protected_branches: [protected_branch])
      end

      let!(:report_approver_rule) do
        create(:report_approver_rule, :scan_finding, merge_request: merge_request,
          approval_project_rule: report_approver_project_rule,
          approvals_required: approvals_required, scan_result_policy_read: scan_result_policy_read)
      end

      before do
        merge_request.update!(target_branch: 'non-protected')
      end

      it_behaves_like 'triggers policy bot comment', false
    end
  end
end
