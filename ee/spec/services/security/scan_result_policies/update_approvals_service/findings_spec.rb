# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  describe '#execute' do
    include_context 'with update approvals service execute setup'

    shared_examples_for 'new vulnerability_states' do |states|
      before do
        report_approver_rule.update!(vulnerability_states: states)
      end

      it 'does not call VulnerabilitiesCountService' do
        expect(Security::ScanResultPolicies::VulnerabilitiesCountService).not_to receive(:new)

        execute
      end
    end

    context 'when there are findings in the current pipeline exceed the allowed limit' do
      it_behaves_like 'new vulnerability_states', ['new_needs_triage']
      it_behaves_like 'new vulnerability_states', ['new_dismissed']
      it_behaves_like 'new vulnerability_states', %w[new_dismissed new_needs_triage]

      it_behaves_like 'does not update approvals_required'
      it_behaves_like 'triggers policy bot comment', true

      it_behaves_like 'persists violation details' do
        let(:expected_violations) { { 'newly_detected' => array_including(uuids) } }
      end

      context 'when vulnerability_states are new_dismissed' do
        let(:vulnerability_states) { %w[new_dismissed] }

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'when vulnerability_states are new_needs_triage' do
        let(:vulnerability_states) { %w[new_needs_triage] }

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when new findings are introduced to previously existing findings and it exceeds the allowed limit' do
        let(:vulnerabilities_allowed) { 4 }
        let_it_be(:new_finding_uuid) { uuids[4] }
        let_it_be(:previously_existing_finding_uuids) { uuids[0..3] }
        let_it_be(:target_pipeline_findings) do
          create_findings_with_vulnerabilities(target_scan, previously_existing_finding_uuids)
        end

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
              reason: 'scan_finding rule violated',
              project_path: project.full_path
            ).and_call_original

          execute
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true

        it_behaves_like 'persists violation details' do
          let(:expected_violations) do
            {
              'newly_detected' => [new_finding_uuid],
              'previously_existing' => array_including(previously_existing_finding_uuids)
            }
          end
        end

        context 'when there are no new dismissed vulnerabilities' do
          let(:vulnerabilities_allowed) { 0 }

          context 'when vulnerability_states is new_needs_triage' do
            let(:vulnerability_states) { %w[new_needs_triage] }

            it_behaves_like 'new vulnerability_states', ['new_needs_triage']
            it_behaves_like 'does not update approvals_required'
          end

          context 'when vulnerability_states are new_dismissed and new_needs_triage' do
            let(:vulnerability_states) { %w[new_dismissed new_needs_triage] }

            it_behaves_like 'new vulnerability_states', %w[new_dismissed new_needs_triage]
            it_behaves_like 'does not update approvals_required'
          end

          context 'when vulnerability_states are empty array' do
            let(:vulnerability_states) { [] }

            it_behaves_like 'new vulnerability_states', []
            it_behaves_like 'does not update approvals_required'
          end

          context 'when vulnerability_states is new_dismissed' do
            let(:vulnerability_states) { %w[new_dismissed] }

            it_behaves_like 'new vulnerability_states', ['new_dismissed']
            it_behaves_like 'sets approvals_required to 0'
            it_behaves_like 'merge request without scan result violations'
          end
        end

        context 'when there are new dismissed vulnerabilities' do
          let(:vulnerabilities_allowed) { 0 }

          before_all do
            vulnerability = create(:vulnerability, :dismissed, project: project)
            create(:vulnerabilities_finding, project: project, uuid: new_finding_uuid,
              vulnerability_id: vulnerability.id)
          end

          context 'when vulnerability_states is new_dismissed' do
            let(:vulnerability_states) { %w[new_dismissed] }

            it_behaves_like 'new vulnerability_states', ['new_dismissed']
            it_behaves_like 'does not update approvals_required'

            it_behaves_like 'persists violation details' do
              let(:expected_violations) do
                { 'newly_detected' => [new_finding_uuid] }
              end
            end
          end

          context 'when vulnerability_states are new_dismissed and new_needs_triage' do
            let(:vulnerability_states) { %w[new_dismissed new_needs_triage] }

            it_behaves_like 'new vulnerability_states', %w[new_dismissed new_needs_triage]
            it_behaves_like 'does not update approvals_required'

            it_behaves_like 'persists violation details' do
              let(:expected_violations) do
                { 'newly_detected' => [new_finding_uuid] }
              end
            end
          end

          context 'when vulnerability_states are empty array' do
            let(:vulnerability_states) { [] }

            it_behaves_like 'new vulnerability_states', []
            it_behaves_like 'does not update approvals_required'

            it_behaves_like 'persists violation details' do
              let(:expected_violations) do
                { 'newly_detected' => [new_finding_uuid] }
              end
            end
          end

          context 'when vulnerability_states is new_needs_triage' do
            let(:vulnerability_states) { %w[new_needs_triage] }

            it_behaves_like 'new vulnerability_states', ['new_needs_triage']
            it_behaves_like 'sets approvals_required to 0'
            it_behaves_like 'merge request without scan result violations'
          end
        end

        context 'when the approval rules had approvals removed' do
          let_it_be(:approval_project_rule) do
            create(:approval_project_rule, :scan_finding, project: project, approvals_required: 2,
              scan_result_policy_read: scan_result_policy_read)
          end

          let!(:report_approver_rule) do
            create(:report_approver_rule, :scan_finding,
              approval_project_rule: approval_project_rule,
              merge_request: merge_request,
              approvals_required: 0,
              scanners: scanners,
              vulnerabilities_allowed: vulnerabilities_allowed,
              severity_levels: severity_levels,
              vulnerability_states: vulnerability_states,
              scan_result_policy_read: scan_result_policy_read
            )
          end

          before do
            create(:protected_branch, project: project, name: merge_request.target_branch)
          end

          it 'resets the required approvals' do
            expect { execute }.to change { report_approver_rule.reload.approvals_required }.to(2)
          end
        end
      end
    end

    context 'when there are preexisting findings that exceed the allowed limit' do
      context 'when target pipeline is not empty' do
        let_it_be(:target_pipeline_findings) { create_findings_with_vulnerabilities(target_scan, uuids) }
        let(:vulnerability_states) { %w[detected] }

        # If vulnerability_states only include previously-existing statuses,
        # the updates are handled by SyncPreexistingStatesApprovalRulesService
        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'does not trigger policy bot comment'

        it 'does not add violations' do
          expect { execute }.not_to change { merge_request.scan_result_policy_violations.count }.from(0)
        end

        context 'when vulnerabilities count does not exceed the allowed limit' do
          let(:vulnerabilities_allowed) { 6 }

          it_behaves_like 'does not update approvals_required'
          it_behaves_like 'does not trigger policy bot comment'

          it 'does not add violations' do
            expect { execute }.not_to change { merge_request.scan_result_policy_violations.count }.from(0)
          end
        end

        context 'when vulnerability_states has only newly detected' do
          let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
          it_behaves_like 'merge request without scan result violations'
        end

        context 'when vulnerability_states are empty array' do
          let(:vulnerability_states) { [] }

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
          it_behaves_like 'merge request without scan result violations'
        end

        context 'when vulnerability_states include detected' do
          let(:base_states) { %w[detected] }

          [
            %w[new_needs_triage],
            %w[new_dismissed],
            %w[new_needs_triage new_dismissed]
          ].each do |states|
            context "and #{states}" do
              let(:vulnerability_states) { base_states + states }

              it_behaves_like 'does not update approvals_required'
              it_behaves_like 'triggers policy bot comment', true
              it_behaves_like 'persists violation details' do
                let(:expected_violations) { { 'previously_existing' => array_including(uuids) } }
              end
            end
          end
        end
      end

      context 'when target pipeline is nil' do
        let_it_be_with_refind(:merge_request) do
          create(:merge_request, source_project: project, target_project: project,
            source_branch: 'feature', target_branch: 'target-branch')
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
        it_behaves_like 'persists violation details' do
          let(:expected_violations) { { 'newly_detected' => array_including(uuids) } }
          let(:expected_context) { { 'pipeline_ids' => [pipeline.id], 'target_pipeline_ids' => [] } }
        end
      end
    end

    context 'when findings missing from the target pipeline already exist as vulnerabilities' do
      # e.g. the target pipeline's scan artifacts expired, so its findings are gone
      let(:vulnerability_states) { %w[detected new_needs_triage] }
      let(:vulnerabilities_allowed) { uuids.count }

      before do
        uuids.each do |uuid|
          create(:vulnerabilities_finding, project: project, scanner: scanner, uuid: uuid,
            vulnerability: create(:vulnerability, project: project))
        end
      end

      it_behaves_like 'sets approvals_required to 0'

      context 'when the allowed count is exceeded' do
        let(:vulnerabilities_allowed) { uuids.count - 1 }

        it_behaves_like 'does not update approvals_required'
      end
    end

    context 'when previously existing findings have states not tracked by the policy' do
      let(:vulnerabilities_allowed) { 0 }

      let_it_be(:target_pipeline_findings) do
        uuids.map do |uuid|
          create(:security_finding, scan: target_scan, scanner: scanner, severity: 'high', uuid: uuid)
        end
      end

      let_it_be(:confirmed_uuid) { uuids[0] }
      let_it_be(:detected_uuid) { uuids[1] }
      let_it_be(:dismissed_uuid) { uuids[2] }
      let_it_be(:resolved_uuid) { uuids[3] }

      before_all do
        {
          confirmed_uuid => :confirmed,
          detected_uuid => :detected,
          dismissed_uuid => :dismissed,
          resolved_uuid => :resolved
        }.each do |uuid, state|
          vulnerability = create(:vulnerability, state, project: project)
          create(:vulnerabilities_finding, project: project, scanner: scanner, uuid: uuid, vulnerability: vulnerability)
        end
      end

      context 'when policy tracks confirmed and new_needs_triage' do
        let(:vulnerability_states) { %w[confirmed new_needs_triage] }

        it 'only includes confirmed UUID in previously_existing violation data' do
          execute

          previously_existing = last_violation.violation_data.dig(
            'violations', 'scan_finding', 'uuids', 'previously_existing'
          )

          expect(previously_existing).to contain_exactly(confirmed_uuid)
        end
      end

      context 'when policy tracks detected and confirmed' do
        let(:vulnerability_states) { %w[detected confirmed new_needs_triage] }

        it 'excludes dismissed and resolved UUIDs from previously_existing violation data' do
          execute

          previously_existing = last_violation.violation_data.dig(
            'violations', 'scan_finding', 'uuids', 'previously_existing'
          )
          expect(previously_existing).to contain_exactly(confirmed_uuid, detected_uuid)
        end
      end
    end

    context 'when the approval rule has vulnerability attributes' do
      let(:report_approver_rule) { nil }
      let_it_be_with_reload(:policy) do
        create(:scan_result_policy_read, project: project, vulnerability_attributes: { fix_available: true })
      end

      let!(:approval_rule) do
        create(:approval_project_rule, :scan_finding, project: project, scanners: scanners,
          scan_result_policy_read: policy)
      end

      let!(:mr_rule) do
        create(:approval_merge_request_rule, :scan_finding, scanners: scanners, merge_request: merge_request,
          approval_project_rule: approval_rule)
      end

      specify do
        expect(Security::ScanResultPolicies::FindingsFinder).to receive(:new).at_least(:once).with(
          anything,
          anything,
          hash_including(fix_available: true, false_positive: nil, known_exploited: nil, epss_score: {},
            enrichment_data_unavailable_action: nil
          )
        ).and_call_original

        execute
      end

      context 'when vulnerability_attributes are nil' do
        before do
          policy.update!(vulnerability_attributes: nil)
        end

        specify do
          expect(Security::ScanResultPolicies::FindingsFinder).to receive(:new).at_least(:once).with(
            anything,
            anything,
            hash_including(fix_available: nil, false_positive: nil, known_exploited: nil, epss_score: {},
              enrichment_data_unavailable_action: nil
            )
          ).and_call_original

          execute
        end
      end

      context 'when vulnerability_attributes include CVE enrichment filters' do
        before do
          policy.update!(vulnerability_attributes: {
            fix_available: true,
            known_exploited: true,
            epss_score: { operator: 'greater_than', value: 0.5 },
            enrichment_data_unavailable: { action: 'block' }
          })
        end

        specify do
          expect(Security::ScanResultPolicies::FindingsFinder).to receive(:new).at_least(:once).with(
            anything,
            anything,
            hash_including(
              fix_available: true,
              false_positive: nil,
              known_exploited: true,
              epss_score: { operator: 'greater_than', value: 0.5 },
              enrichment_data_unavailable_action: 'block'
            )
          ).and_call_original

          execute
        end
      end
    end
  end

  def create_findings_with_vulnerabilities(scan, uuids)
    uuids.each do |uuid|
      create(:security_finding, scan: scan, scanner: scanner, severity: 'high', uuid: uuid)

      vulnerability = create(:vulnerability, project: project)
      create(:vulnerabilities_finding, project: project, scanner: scanner, uuid: uuid, vulnerability: vulnerability)
    end
  end
end
