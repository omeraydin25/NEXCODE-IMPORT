# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::SyncAnyMergeRequestRulesService, feature_category: :security_policy_management do
  include RepoHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_reload(:project) { create(:project, :small_repo) }
  let(:service) { described_class.new(merge_request) }
  let_it_be_with_reload(:merge_request) { create(:ee_merge_request, source_project: project) }

  before do
    stub_licensed_features(security_orchestration_policies: true)
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    let(:approvals_required) { 1 }
    let(:unsigned_commit_sha) { 'dcba5678' * 5 }
    let(:signed_commit) { instance_double(Commit, has_signature?: true, id: 'abcd1234' * 5) }
    let(:unsigned_commit) { instance_double(Commit, has_signature?: false, id: unsigned_commit_sha) }
    let_it_be(:protected_branch, freeze: false) do
      create(:protected_branch, name: merge_request.target_branch, project: project)
    end

    let_it_be(:policy_configuration) do
      create(:security_orchestration_policy_configuration, project: project)
    end

    let_it_be(:security_policy) do
      create(:security_policy,
        security_orchestration_policy_configuration: policy_configuration)
    end

    let_it_be(:any_mr_approval_policy_rule, reload: true) do
      rule = create(:approval_policy_rule, :any_merge_request, security_policy: security_policy, rule_index: 0)
      create(:approval_policy_rule_project_link, project: project, approval_policy_rule: rule)
      rule
    end

    let_it_be(:scan_result_policy_read, reload: true) do
      create(:scan_result_policy_read, project: project,
        approval_policy_rule: any_mr_approval_policy_rule,
        security_orchestration_policy_configuration: policy_configuration)
    end

    let!(:approval_project_rule) do
      create(:approval_project_rule, :any_merge_request, project: project, approvals_required: approvals_required,
        applies_to_all_protected_branches: true, protected_branches: [protected_branch],
        scan_result_policy_read: scan_result_policy_read,
        approval_policy_rule: any_mr_approval_policy_rule)
    end

    let!(:approver_rule) do
      create(:report_approver_rule, :any_merge_request, merge_request: merge_request,
        approval_project_rule: approval_project_rule, approvals_required: approvals_required,
        scan_result_policy_read: scan_result_policy_read,
        approval_policy_rule: any_mr_approval_policy_rule)
    end

    shared_examples_for 'does not update approval rules' do
      it 'does not update approval rules' do
        expect { execute }.not_to change { approver_rule.reload.approvals_required }
      end
    end

    shared_examples_for 'sets approvals_required to 0' do
      it 'sets approvals_required to 0' do
        expect { execute }.to change { approver_rule.reload.approvals_required }.to(0)
      end
    end

    context 'when merge_request is merged' do
      before do
        merge_request.update!(state: 'merged')
      end

      it_behaves_like 'does not update approval rules'
      it_behaves_like 'does not trigger policy bot comment'

      it 'creates no violation records' do
        expect { execute }.not_to change { merge_request.scan_result_policy_violations.count }
      end

      it 'does not create a log' do
        expect(Gitlab::AppJsonLogger).not_to receive(:info)

        execute
      end
    end

    describe 'approval rules' do
      context 'without violations' do
        context 'when policy targets unsigned commits and there are only signed commits in merge request' do
          before do
            scan_result_policy_read.update!(commits: :unsigned)
            any_mr_approval_policy_rule.update!(
              content: any_mr_approval_policy_rule.content.merge('commits' => 'unsigned'))
            allow(merge_request).to receive(:commits).and_return([signed_commit])
          end

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
          it_behaves_like 'merge request without scan result violations'
          it_behaves_like 'does not trigger policy bot comment for archived project' do
            let(:archived_project) { merge_request.project }
          end

          it 'triggers the merge request subscriptions only when approvals_required changes' do
            expect(GraphqlTriggers).to receive(:merge_request_approval_state_updated).with(merge_request).once

            2.times { described_class.new(merge_request).execute }
          end

          it 'logs only the evaluation and not a violated rule' do
            expect(Gitlab::AppJsonLogger).to receive(:info).with(
              hash_including(
                message: 'Evaluating any_merge_request rules from approval policies',
                scan_result_policy_reads_count: 1,
                violated_policies_count: 0,
                violated_approval_rules_count: 0,
                unviolated_approval_rules_count: 1
              )
            )

            execute
          end
        end

        context 'when target branch is not protected' do
          before do
            scan_result_policy_read.update!(commits: :any)
            any_mr_approval_policy_rule.update!(
              content: any_mr_approval_policy_rule.content.merge('commits' => 'any'))
            merge_request.update!(target_branch: 'non-protected')
          end

          it_behaves_like 'sets approvals_required to 0'
          it_behaves_like 'triggers policy bot comment', false
          it_behaves_like 'merge request without scan result violations'
          it_behaves_like 'does not trigger policy bot comment for archived project' do
            let(:archived_project) { merge_request.project }
          end
        end
      end

      context 'with violations' do
        let(:policy_commits) { :any }
        let(:merge_request_commits) { [unsigned_commit] }

        before do
          scan_result_policy_read.update!(commits: policy_commits)
          any_mr_approval_policy_rule.update!(
            content: any_mr_approval_policy_rule.content.merge('commits' => policy_commits&.to_s))
          allow(merge_request).to receive(:commits).and_return(merge_request_commits)
        end

        describe 'branch exceptions' do
          subject(:violation_exists?) do
            Security::ScanResultPolicyViolation
              .exists?(merge_request_id: merge_request.id, scan_result_policy_id: scan_result_policy_read.id)
          end

          before do
            any_mr_approval_policy_rule.update!(
              content: any_mr_approval_policy_rule.content.merge('branch_exceptions' => branch_exceptions))

            execute
          end

          where(:branch_exceptions, :violated?) do
            [lazy { merge_request.target_branch }]                                                         | false
            [lazy { merge_request.target_branch.reverse }]                                                 | true
            [lazy { { name: merge_request.target_branch,         full_path: project.full_path } }]         | false
            [lazy { { name: merge_request.target_branch.reverse, full_path: project.full_path } }]         | true
            [lazy { { name: merge_request.target_branch,         full_path: project.full_path.reverse } }] | true
          end

          with_them do
            it { is_expected.to be(violated?) }
          end
        end

        context 'when an earlier policy is scoped away and a later policy excepts the target branch' do
          let(:scoped_away_policy) do
            build(:approval_policy, :any_merge_request,
              policy_scope: { projects: { including: [{ id: non_existing_record_id }] } })
          end

          let(:excepting_policy) do
            build(:approval_policy,
              rules: [{
                type: Security::ScanResultPolicy::ANY_MERGE_REQUEST,
                branches: ['protected'],
                branch_exceptions: [merge_request.target_branch],
                commits: 'any'
              }])
          end

          let(:policy_yaml) do
            build(:orchestration_policy_yaml,
              approval_policy: [scoped_away_policy, build(:approval_policy, :any_merge_request), excepting_policy])
          end

          before do
            scan_result_policy_read.update!(orchestration_policy_idx: 1, rule_idx: 0)

            allow_next_instance_of(Repository) do |repository|
              allow(repository).to receive(:blob_data_at).and_return(policy_yaml)
            end
          end

          it_behaves_like 'does not update approval rules'
          it_behaves_like 'merge request with scan result violations'
        end

        context 'when the policy rule cannot be resolved' do
          before do
            scan_result_policy_read.update!(approval_policy_rule: nil, orchestration_policy_idx: 1)
            # The MR rule still links the rule this read no longer has; drop it so the result ignores id sequences.
            approver_rule.destroy!
          end

          it 'treats the policy as violated' do
            execute

            expect(merge_request.scan_result_policy_violations.pluck(:scan_result_policy_id))
              .to include(scan_result_policy_read.id)
          end
        end

        context 'when a legacy read id equals the approval policy rule id of an unviolated approval rule' do
          let(:colliding_id) { non_existing_record_id }
          let!(:legacy_read) do
            create(:scan_result_policy_read, id: colliding_id, project: project, commits: :any,
              orchestration_policy_idx: 1, security_orchestration_policy_configuration: policy_configuration)
          end

          before do
            unviolated_policy_rule = create(:approval_policy_rule, :any_merge_request, id: colliding_id,
              security_policy: security_policy, rule_index: 1)
            create(:report_approver_rule, :any_merge_request, merge_request: merge_request,
              approvals_required: 1, approval_policy_rule: unviolated_policy_rule)
          end

          it 'keeps the legacy read violation' do
            execute

            expect(merge_request.scan_result_policy_violations.pluck(:scan_result_policy_id))
              .to include(legacy_read.id)
          end
        end

        context 'when both the read and the merge request approval rule are legacy' do
          before do
            scan_result_policy_read.update!(approval_policy_rule: nil, orchestration_policy_idx: 1)
            approver_rule.update!(approval_policy_rule: nil)
          end

          it_behaves_like 'does not update approval rules'

          it 'keeps the legacy read violation' do
            execute

            expect(merge_request.scan_result_policy_violations.pluck(:scan_result_policy_id))
              .to include(scan_result_policy_read.id)
          end
        end

        describe 'skipping the branch computation when the policy already has approval rules' do
          let(:branch_service) { Security::SecurityOrchestrationPolicies::PolicyBranchesService }

          context 'when the current merge request already has an approval rule for the policy' do
            it 'short-circuits and does not compute the policy branches' do
              expect(branch_service).not_to receive(:new)

              execute
            end

            it_behaves_like 'merge request with scan result violations'
            it_behaves_like 'triggers policy bot comment', true
          end

          context 'when only another merge request has an approval rule for the policy' do
            let!(:approver_rule) { nil }

            let_it_be(:other_merge_request) do
              create(:ee_merge_request, source_project: project, target_branch: 'other')
            end

            before do
              create(:report_approver_rule, :any_merge_request, merge_request: other_merge_request,
                approval_project_rule: approval_project_rule, approvals_required: 1,
                scan_result_policy_read: scan_result_policy_read,
                approval_policy_rule: any_mr_approval_policy_rule)
            end

            it 'does not short-circuit and computes the policy branches for the current merge request' do
              expect_next_instance_of(branch_service) do |instance|
                expect(instance).to receive(:scan_result_branches).and_return([merge_request.target_branch])
              end

              execute
            end

            it_behaves_like 'merge request with scan result violations'
          end
        end

        context 'when approvals are optional' do
          let(:approvals_required) { 0 }

          it_behaves_like 'does not update approval rules'
          it_behaves_like 'triggers policy bot comment', true
          it_behaves_like 'does not trigger policy bot comment for archived project' do
            let(:archived_project) { merge_request.project }
          end
        end

        context 'when approvals are required but approval_merge_request_rules have been made optional' do
          let!(:approval_project_rule) do
            create(:approval_project_rule, :any_merge_request, project: project, approvals_required: 1,
              scan_result_policy_read: scan_result_policy_read,
              approval_policy_rule: any_mr_approval_policy_rule)
          end

          let!(:approver_rule) do
            create(:report_approver_rule, :any_merge_request, merge_request: merge_request,
              approval_project_rule: approval_project_rule, approvals_required: 0,
              scan_result_policy_read: scan_result_policy_read,
              approval_policy_rule: any_mr_approval_policy_rule)
          end

          it 'resets the required approvals' do
            expect { execute }.to change { approver_rule.reload.approvals_required }.to(1)
          end

          it_behaves_like 'triggers policy bot comment', true
          it_behaves_like 'does not trigger policy bot comment for archived project' do
            let(:archived_project) { merge_request.project }
          end
        end

        where(:policy_commits, :merge_request_commits, :expected_violation) do
          :unsigned | [ref(:unsigned_commit)] | [ref(:unsigned_commit_sha)]
          :unsigned | [ref(:signed_commit), ref(:unsigned_commit)] | [ref(:unsigned_commit_sha)]
          :any      | [ref(:signed_commit)] | true
          :any      | [ref(:unsigned_commit)] | true
        end

        with_them do
          it_behaves_like 'does not update approval rules'
          it_behaves_like 'triggers policy bot comment', true
          it_behaves_like 'merge request with scan result violations'

          it 'logs violated rules' do
            expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
              message: 'Evaluating any_merge_request rules from approval policies'))
            expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(message: 'Updating MR approval rule'))

            execute
          end

          it 'persists violation details' do
            expect { execute }
              .to change { merge_request.scan_result_policy_violations.last&.violation_data }
                              .from(nil)
                              .to('violations' => { 'any_merge_request' => { 'commits' => expected_violation } })
          end

          it_behaves_like 'when no policy is applicable due to the policy scope' do
            it_behaves_like 'does not update approval rules'
          end
        end
      end

      # Regression test for https://gitlab.com/gitlab-org/gitlab/-/issues/617882: a leftover legacy
      # approval rule (predating the approval_policy_rule_id addressing scheme, so
      # approval_policy_rule_id is nil) can never be matched by `policy_ids` here, so it must not be
      # force-zeroed as a side effect of being unmatchable - that would silently disable a policy's
      # approval requirement on it, while a correctly-linked duplicate stays required.
      context 'when a legacy approval rule with no approval_policy_rule_id duplicates a current rule' do
        let(:merge_request_commits) { [unsigned_commit] }

        let_it_be(:legacy_scan_result_policy_read) do
          create(:scan_result_policy_read, project: project,
            security_orchestration_policy_configuration: policy_configuration)
        end

        let_it_be(:legacy_approval_project_rule) do
          create(:approval_project_rule, :any_merge_request, project: project, approvals_required: 1,
            applies_to_all_protected_branches: true, protected_branches: [protected_branch],
            scan_result_policy_read: legacy_scan_result_policy_read)
        end

        let!(:legacy_approver_rule) do
          create(:report_approver_rule, :any_merge_request, merge_request: merge_request,
            approval_project_rule: legacy_approval_project_rule, approvals_required: 1,
            scan_result_policy_read: legacy_scan_result_policy_read)
        end

        before do
          scan_result_policy_read.update!(commits: :any)
          any_mr_approval_policy_rule.update!(content: any_mr_approval_policy_rule.content.merge('commits' => 'any'))
          allow(merge_request).to receive(:commits).and_return(merge_request_commits)
        end

        it 'does not force-zero the unmatchable legacy rule while the current rule stays required',
          :aggregate_failures do
          execute

          expect(approver_rule.reload).to have_attributes(approvals_required: 1, overridden?: false)
          expect(legacy_approver_rule.reload.approvals_required).to eq(1)

          expect(merge_request.scan_result_policy_violations.count).to eq(1)
        end

        context 'when FF is enabled and a second unviolated rule has approval_policy_rule_id present' do
          # A second policy on the same configuration (distinct policy_index avoids uniqueness conflict).
          let_it_be(:second_security_policy) do
            create(:security_policy,
              security_orchestration_policy_configuration: policy_configuration,
              policy_index: 1)
          end

          # Targets unsigned commits; with only signed commits in the MR this source is unviolated.
          let_it_be(:second_approval_policy_rule) do
            rule = create(:approval_policy_rule, :any_merge_request, security_policy: second_security_policy,
              rule_index: 0,
              content: { 'type' => 'any_merge_request', 'branches' => [], 'commits' => 'unsigned' })
            create(:approval_policy_rule_project_link, project: project, approval_policy_rule: rule)
            rule
          end

          let_it_be(:second_scan_result_policy_read) do
            create(:scan_result_policy_read, project: project,
              approval_policy_rule: second_approval_policy_rule,
              security_orchestration_policy_configuration: policy_configuration,
              commits: :unsigned,
              orchestration_policy_idx: 1)
          end

          let_it_be(:second_approval_project_rule) do
            create(:approval_project_rule, :any_merge_request, project: project, approvals_required: 1,
              applies_to_all_protected_branches: true, protected_branches: [protected_branch],
              scan_result_policy_read: second_scan_result_policy_read,
              approval_policy_rule: second_approval_policy_rule)
          end

          let!(:second_approver_rule) do
            create(:report_approver_rule, :any_merge_request, merge_request: merge_request,
              approval_project_rule: second_approval_project_rule, approvals_required: 1,
              scan_result_policy_read: second_scan_result_policy_read,
              approval_policy_rule: second_approval_policy_rule)
          end

          # Only signed commits: second policy (unsigned) is unviolated; outer policy (any) stays violated.
          let(:merge_request_commits) { [signed_commit] }

          it 'zeroes only the rule addressable by approval_policy_rule_id, not the nil-id legacy rule',
            :aggregate_failures do
            execute

            expect(second_approver_rule.reload.approvals_required).to eq(0)
            expect(legacy_approver_rule.reload.approvals_required).to eq(1)
          end
        end
      end

      describe 'policies with no approval rules' do
        let!(:approver_rule) { nil }

        context 'when policies target commits' do
          let(:violation) { merge_request.scan_result_policy_violations.first }

          let_it_be(:commits_security_policy) do
            create(:security_policy,
              security_orchestration_policy_configuration: policy_configuration,
              policy_index: 2)
          end

          let_it_be(:commits_approval_policy_rule, reload: true) do
            rule = create(:approval_policy_rule, :any_merge_request,
              security_policy: commits_security_policy, rule_index: 0,
              content: { 'type' => 'any_merge_request', 'branches' => [], 'commits' => 'unsigned' })
            create(:approval_policy_rule_project_link, project: project, approval_policy_rule: rule)
            rule
          end

          let_it_be(:scan_result_policy_read_with_commits, reload: true) do
            create(:scan_result_policy_read, project: project, commits: :unsigned, rule_idx: 0,
              approval_policy_rule: commits_approval_policy_rule,
              security_orchestration_policy_configuration: policy_configuration)
          end

          before do
            # Remove the outer APR's project link so only commits_approval_policy_rule is found
            Security::ApprovalPolicyRuleProjectLink
              .where(approval_policy_rule: any_mr_approval_policy_rule, project: project).delete_all
            allow(merge_request).to receive(:commits).and_return([unsigned_commit])
          end

          it 'creates violations for policies that have no approval rules' do
            expect { execute }.to change { merge_request.scan_result_policy_violations.count }.by(1)
            expect(violation.scan_result_policy_read).to(eq scan_result_policy_read_with_commits)
            expect(violation.violation_data)
              .to match('violations' => { 'any_merge_request' => { 'commits' => [unsigned_commit_sha] } })
          end

          it 'logs the violated policy that has no approval rule to enforce it' do
            allow(Gitlab::AppJsonLogger).to receive(:info)

            execute

            expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
              message: 'Evaluating any_merge_request rules from approval policies',
              merge_request_id: merge_request.id,
              scan_result_policy_reads_count: 1,
              violated_policies_count: 1,
              violated_approval_rules_count: 0
            ))
          end

          context 'with previous violation for policy that is now unviolated' do
            let!(:unrelated_violation) do
              create(:scan_result_policy_violation, scan_result_policy_read: scan_result_policy_read_with_commits,
                approval_policy_rule: commits_approval_policy_rule,
                merge_request: merge_request)
            end

            before do
              allow(merge_request).to receive(:commits).and_return([signed_commit])
            end

            it 'removes the violation record' do
              expect { execute }.to change { merge_request.scan_result_policy_violations.count }.by(-1)
            end
          end

          context 'when target branch is not protected' do
            before do
              merge_request.update!(target_branch: 'non-protected')
              commits_approval_policy_rule.update!(
                content: commits_approval_policy_rule.content.merge('branches' => ['protected']))
            end

            it_behaves_like 'triggers policy bot comment', false
            it_behaves_like 'merge request without scan result violations' do
              let(:scan_result_policy_read) { scan_result_policy_read_with_commits }
            end

            it_behaves_like 'does not trigger policy bot comment for archived project' do
              let(:archived_project) { merge_request.project }
            end
          end

          context 'when there are other approval rules' do
            let_it_be(:scan_finding_project_rule) do
              create(:approval_project_rule, :scan_finding, project: project,
                scan_result_policy_read: scan_result_policy_read_with_commits, approvals_required: 1)
            end

            let!(:another_approver_rule) { approver_rule }

            let_it_be(:license_scanning_project_rule) do
              create(:approval_project_rule, :scan_finding, project: project,
                scan_result_policy_read: scan_result_policy_read_with_commits, approvals_required: 1)
            end

            let_it_be(:scan_finding_merge_request_rule) do
              create(:report_approver_rule, :scan_finding, merge_request: merge_request,
                approval_project_rule: scan_finding_project_rule, approvals_required: 0,
                scan_result_policy_read: scan_result_policy_read_with_commits)
            end

            let_it_be(:license_scanning_merge_request_rule) do
              create(:report_approver_rule, :license_scanning, merge_request: merge_request,
                approval_project_rule: license_scanning_project_rule, approvals_required: 0,
                scan_result_policy_read: scan_result_policy_read_with_commits)
            end

            it 'does not reset required approvals' do
              execute

              expect(scan_finding_merge_request_rule.reload.approvals_required).to eq 0
              expect(license_scanning_merge_request_rule.reload.approvals_required).to eq 0
            end
          end
        end

        context 'when the policies are not targeting commits' do
          before do
            scan_result_policy_read.update!(commits: nil)
            Security::ApprovalPolicyRuleProjectLink
              .where(approval_policy_rule: any_mr_approval_policy_rule, project: project).delete_all
          end

          it_behaves_like 'merge request without scan result violations', previous_violation: false

          it 'logs that no policy reads were found' do
            expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
              message: 'Skipping any_merge_request rules: no scan_result_policy_reads targeting commits',
              merge_request_id: merge_request.id,
              merge_request_iid: merge_request.iid,
              scan_result_policy_reads_count: 0
            ))

            execute
          end
        end
      end
    end

    context 'when storing violation detail data' do
      let(:policy_commits) { :unsigned }
      let(:max_array_limit) { 2 }
      let(:merge_request_commits) { Array.new(max_array_limit + 3) { unsigned_commit } }

      before do
        stub_const('Security::ScanResultPolicyViolationDetail::MAX_ARRAY_LIMIT', max_array_limit)

        scan_result_policy_read.update!(commits: policy_commits)
        any_mr_approval_policy_rule.update!(
          content: any_mr_approval_policy_rule.content.merge('commits' => policy_commits.to_s))
        allow(merge_request).to receive(:commits).and_return(merge_request_commits)
      end

      it 'stores trimmed commit shas in the violation detail row' do
        execute

        detail = Security::ScanResultPolicyViolationDetail.order(:id).last
        expect(detail.commit_shas).to eq(merge_request_commits.first(max_array_limit).map(&:id))
      end

      it 'stores total commit count in violation detail metadata' do
        execute

        detail = Security::ScanResultPolicyViolationDetail.order(:id).last
        expect(detail.metadata).to include('total_commit_shas_count' => merge_request_commits.size)
      end

      context 'when policy targets any commits (not unsigned)' do
        let(:policy_commits) { :any }

        it 'does not create violation details' do
          expect { execute }.not_to change { Security::ScanResultPolicyViolationDetail.count }
        end
      end

      context 'when the feature flag is disabled' do
        let(:policy_commits) { :unsigned }

        before do
          stub_feature_flags(dual_write_scan_result_policy_violation_details: false)
        end

        it 'does not create violation details' do
          expect { execute }.not_to change { Security::ScanResultPolicyViolationDetail.count }
        end
      end
    end
  end
end
