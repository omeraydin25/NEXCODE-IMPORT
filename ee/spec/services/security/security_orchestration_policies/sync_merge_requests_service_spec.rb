# frozen_string_literal: true

require "spec_helper"

RSpec.describe Security::SecurityOrchestrationPolicies::SyncMergeRequestsService, feature_category: :security_policy_management do
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:project, freeze: false) { create(:project, group: group) }
  let_it_be(:policy_configuration, freeze: false) do
    create(:security_orchestration_policy_configuration, project: project)
  end

  let_it_be(:group_policy_configuration, freeze: false) do
    create(:security_orchestration_policy_configuration, project: nil, namespace: group)
  end

  let_it_be(:security_policy, freeze: false) do
    create(:security_policy, security_orchestration_policy_configuration: policy_configuration)
  end

  let_it_be(:approval_policy_rule, freeze: false) do
    create(:approval_policy_rule, security_policy: security_policy)
  end

  let_it_be(:container_scanning_project_approval_rule, freeze: false) do
    create(:approval_project_rule, :scan_finding,
      project: project,
      approval_policy_rule: approval_policy_rule,
      security_orchestration_policy_configuration: policy_configuration,
      scanners: %w[container_scanning]
    )
  end

  let_it_be(:sast_project_approval_rule, freeze: false) do
    create(:approval_project_rule, :scan_finding,
      project: project,
      approval_policy_rule: approval_policy_rule,
      security_orchestration_policy_configuration: policy_configuration,
      scanners: %w[sast]
    )
  end

  let_it_be(:project_approval_rule_from_group, freeze: false) do
    create(:approval_project_rule, :scan_finding,
      project: project,
      security_orchestration_policy_configuration: group_policy_configuration,
      scanners: %w[sast]
    )
  end

  let_it_be(:approval_policy_rule_project_link, freeze: false) do
    create(:approval_policy_rule_project_link,
      project: project,
      approval_policy_rule: approval_policy_rule
    )
  end

  let_it_be(:draft_merge_request, freeze: false) do
    create(:merge_request, :draft_merge_request, source_project: project, source_branch: "draft")
  end

  let_it_be(:opened_merge_request, freeze: false) { create(:merge_request, :opened, source_project: project) }
  let_it_be(:merged_merge_request, freeze: false) { create(:merge_request, :merged, source_project: project) }
  let_it_be(:closed_merge_request, freeze: false) { create(:merge_request, :closed, source_project: project) }

  let_it_be(:protected_branch, freeze: false) do
    create(:protected_branch, project: project, name: opened_merge_request.target_branch)
  end

  let_it_be(:opened_mr_rule, freeze: false) do
    create(:report_approver_rule, :scan_finding,
      merge_request: opened_merge_request,
      approval_policy_rule: approval_policy_rule,
      security_orchestration_policy_configuration: policy_configuration
    )
  end

  let_it_be(:draft_mr_rule, freeze: false) do
    create(:report_approver_rule, :scan_finding,
      merge_request: draft_merge_request,
      approval_policy_rule: approval_policy_rule,
      security_orchestration_policy_configuration: policy_configuration
    )
  end

  before do
    create(:approval_merge_request_rule_source,
      approval_merge_request_rule: opened_mr_rule,
      approval_project_rule: container_scanning_project_approval_rule
    )
    create(:approval_merge_request_rule_source,
      approval_merge_request_rule: draft_mr_rule,
      approval_project_rule: container_scanning_project_approval_rule
    )
  end

  describe '.new' do
    it 'raises ArgumentError when neither security_policy nor policy_configuration_id is provided' do
      expect { described_class.new(project: project) }
        .to raise_error(ArgumentError, 'security_policy or policy_configuration_id is required')
    end
  end

  describe "#execute" do
    subject(:execute) { described_class.new(project: project, security_policy: security_policy).execute }

    context 'without head_pipeline for merge request' do
      it 'does not trigger workers' do
        expect(::Ci::SyncReportsToReportApprovalRulesWorker).not_to receive(:perform_async)
        expect(::Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker)
          .not_to receive(:bulk_perform_in_with_contexts)

        execute
      end
    end

    context 'with head_pipeline' do
      let(:head_pipeline) { create(:ci_pipeline, project: project, ref: opened_merge_request.source_branch) }

      before do
        opened_merge_request.update!(head_pipeline_id: head_pipeline.id)
      end

      it 'triggers both workers' do
        expect(::Ci::SyncReportsToReportApprovalRulesWorker).to receive(:perform_async).with(head_pipeline.id)

        expect(::Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker)
          .to receive(:bulk_perform_in_with_contexts) do |delay, batch, arguments_proc:, context_proc:|
            expect(delay).to eq(described_class::PIPELINES_BATCH_BASE_DELAY)
            expect(batch).to eq([head_pipeline.id])
            expect(arguments_proc.call(head_pipeline.id)).to eq([head_pipeline.id])
            expect(context_proc.call(head_pipeline.id)).to eq(project: project)
          end

        execute
      end

      context 'when pipelines exceed PIPELINES_BATCH_SIZE' do
        let!(:second_head_pipeline) do
          create(:ci_pipeline, project: project, ref: draft_merge_request.source_branch)
        end

        before do
          draft_merge_request.update!(head_pipeline_id: second_head_pipeline.id)
          stub_const("#{described_class}::PIPELINES_BATCH_SIZE", 1)
        end

        it 'schedules findings sync in staggered batches with incremented delays' do
          calls = []

          allow(::Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker)
            .to receive(:bulk_perform_in_with_contexts) do |delay, batch, **_|
              calls << [delay, batch]
            end

          execute

          expect(calls.size).to eq(2)
          expect(calls.map(&:first)).to eq([
            described_class::PIPELINES_BATCH_BASE_DELAY,
            described_class::PIPELINES_BATCH_BASE_DELAY + described_class::PIPELINES_BATCH_DELAY
          ])
          expect(calls.flat_map(&:last)).to contain_exactly(head_pipeline.id, second_head_pipeline.id)
        end
      end
    end

    it "synchronizes rules to opened merge requests" do
      execute

      [opened_merge_request, draft_merge_request].each do |mr|
        expect(mr.approval_rules.scan_finding.count).to be(2)
      end
    end

    describe 'evaluation jobs' do
      let_it_be(:scan_result_policy_read, freeze: false) do
        create(:scan_result_policy_read, :targeting_commits, project: project,
          security_orchestration_policy_configuration: policy_configuration)
      end

      let(:legacy_workers) do
        [
          ::Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker,
          ::Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker,
          ::Security::UnenforceablePolicyRulesNotificationWorker,
          ::Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker
        ]
      end

      it 'enqueues one evaluation job per open merge request and none of the per-step jobs', :aggregate_failures do
        legacy_workers.each { |worker| expect(worker).not_to receive(:perform_async) }
        expect(::Security::ScanResultPolicies::EvaluateMergeRequestWorker)
          .to receive(:perform_async).with(opened_merge_request.id)
        expect(::Security::ScanResultPolicies::EvaluateMergeRequestWorker)
          .to receive(:perform_async).with(draft_merge_request.id)

        execute
      end

      it 'enqueues one evaluation job per merge request across sweeps in a row', :clean_gitlab_redis_queues do
        2.times { described_class.new(project: project, security_policy: security_policy).execute }

        expect(::Security::ScanResultPolicies::EvaluateMergeRequestWorker.jobs.pluck('args'))
          .to contain_exactly([opened_merge_request.id], [draft_merge_request.id])
      end

      context 'when approval_policy_sync_single_evaluation_job is disabled' do
        before do
          stub_feature_flags(approval_policy_sync_single_evaluation_job: false)
        end

        it 'does not enqueue the evaluation job' do
          expect(::Security::ScanResultPolicies::EvaluateMergeRequestWorker).not_to receive(:perform_async)

          execute
        end

        describe 'fail-open rules' do
          it 'unblocks fail-open rules' do
            expect(::Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker).to receive(:perform_async).twice

            execute
          end
        end

        describe '#notify_for_policy_violations' do
          it 'enqueues UnenforceablePolicyRulesNotificationWorker' do
            expect(::Security::UnenforceablePolicyRulesNotificationWorker).to(
              receive(:perform_async).with(opened_merge_request.id, { 'force_without_approval_rules' => true })
            )
            expect(::Security::UnenforceablePolicyRulesNotificationWorker).to(
              receive(:perform_async).with(draft_merge_request.id, { 'force_without_approval_rules' => true })
            )

            execute
          end
        end

        context "when scan_result_policy_read targets commits" do
          it "enqueues SyncAnyMergeRequestApprovalRulesWorker with opened merge requests" do
            expect(::Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker).to(
              receive(:perform_async).with(opened_merge_request.id)
            )
            expect(::Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker).to(
              receive(:perform_async).with(draft_merge_request.id)
            )

            execute
          end
        end

        context 'when merge request has scan_finding rules' do
          before do
            create(:approval_project_rule, :any_merge_request, :for_all_protected_branches,
              project: project,
              approval_policy_rule: approval_policy_rule,
              security_orchestration_policy_configuration: policy_configuration
            )
          end

          it "enqueues SyncPreexistingStatesApprovalRulesWorker with opened merge requests" do
            expect(::Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker).to(
              receive(:perform_async).with(opened_merge_request.id)
            )
            expect(::Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker).to(
              receive(:perform_async).with(draft_merge_request.id)
            )

            execute
          end
        end
      end
    end

    it "does not synchronize rules to merged or closed requests" do
      execute

      [merged_merge_request, closed_merge_request].each do |mr|
        expect(mr.approval_rules.scan_finding.count).to be(0)
      end
    end

    it "does not synchronize rules of another policy configuration" do
      execute

      [opened_merge_request, draft_merge_request].each do |mr|
        expect(mr.approval_rules.map(&:approval_project_rule)).not_to include(project_approval_rule_from_group)
      end
    end

    context "when merge request is synchronized" do
      context "when fully synchronized" do
        it "does not alter rules" do
          expect { execute }.not_to change { opened_merge_request.approval_rules.map(&:attributes) }
        end
      end

      context "when partially synchronized" do
        before do
          opened_merge_request.approval_rules.reload.first.destroy!
        end

        it "creates missing rules" do
          expect { execute }.to change { opened_merge_request.approval_rules.count }.by(2)
        end
      end

      context "when project rule is dirty" do
        let(:states) { %w[detected confirmed] }
        let(:rule) { opened_merge_request.approval_rules.reload.last }

        before do
          sast_project_approval_rule.update_attribute(:vulnerability_states, states)
        end

        it "synchronizes the updated rule" do
          execute

          expect(rule.reload.vulnerability_states).to eq(states)
        end
      end
    end

    context 'when initialized with policy_configuration_id instead of security_policy' do
      subject(:execute) do
        described_class.new(project: project, policy_configuration_id: policy_configuration.id).execute
      end

      it 'applies only the configuration\'s project approval rules to open merge requests', :aggregate_failures do
        expect { execute }.to change { opened_merge_request.reload.approval_rules.count }.from(1).to(2)

        expect(opened_merge_request.approval_rules.map(&:approval_project_rule))
          .to contain_exactly(container_scanning_project_approval_rule, sast_project_approval_rule)
      end
    end

    it_behaves_like 'policy metrics with logging', described_class::HISTOGRAM do
      let(:expected_logged_data) do
        {
          "class" => described_class.name,
          "duration" => kind_of(Float),
          "project_id" => project.id,
          "configuration_id" => policy_configuration.id
        }
      end
    end
  end

  describe 'change-gated sweep' do
    let_it_be(:gated_project, freeze: false) { create(:project) }
    let_it_be(:gated_configuration, freeze: false) do
      create(:security_orchestration_policy_configuration, project: gated_project)
    end

    let_it_be(:gated_policy, freeze: false) do
      create(:security_policy, security_orchestration_policy_configuration: gated_configuration)
    end

    let_it_be(:gated_policy_rule, freeze: false) { create(:approval_policy_rule, security_policy: gated_policy) }
    let_it_be_with_refind(:gated_project_rule) do
      create(:approval_project_rule, :scan_finding,
        project: gated_project,
        approvals_required: 1,
        users: [create(:user)],
        groups: [create(:group)],
        severity_levels: %w[high],
        approval_policy_rule: gated_policy_rule,
        scan_result_policy_read: create(:scan_result_policy_read,
          project: gated_project, approval_policy_rule_id: gated_policy_rule.id,
          security_orchestration_policy_configuration: gated_configuration),
        security_orchestration_policy_configuration: gated_configuration
      )
    end

    let_it_be(:gated_merge_request, freeze: false) { create(:merge_request, :opened, source_project: gated_project) }
    let_it_be_with_refind(:gated_protected_branch) do
      create(:protected_branch, project: gated_project, name: gated_merge_request.target_branch)
    end

    before_all do
      create(:approval_policy_rule_project_link, project: gated_project, approval_policy_rule: gated_policy_rule)
    end

    def sweep(reevaluate_all_merge_requests: false)
      # A fresh project, as in a new job: it memoizes its protected branches
      described_class.new(
        project: Project.find(gated_project.id), security_policy: gated_policy,
        reevaluate_all_merge_requests: reevaluate_all_merge_requests
      ).execute
    end

    def write_statements
      ActiveRecord::QueryRecorder.new { sweep }.log
        .grep(%r{\A\s*(?:/\*.*?\*/\s*)?(?:INSERT|UPDATE|DELETE)\b}i)
    end

    def merge_request_rule
      gated_merge_request.approval_rules.report_approver.sole
    end

    def violation
      Security::ScanResultPolicyViolation.find_by(merge_request: gated_merge_request)
    end

    def expect_no_reevaluation
      expect(Security::ScanResultPolicies::EvaluateMergeRequestWorker).not_to receive(:perform_async)
      expect(Security::UnenforceablePolicyRulesNotificationWorker).not_to receive(:perform_async)
      expect(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker).not_to receive(:perform_async)
      expect(Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker).not_to receive(:perform_async)
    end

    def expect_reevaluation
      expect(Security::ScanResultPolicies::EvaluateMergeRequestWorker)
        .to receive(:perform_async).with(gated_merge_request.id)
      expect(Security::UnenforceablePolicyRulesNotificationWorker).not_to receive(:perform_async)
    end

    def expect_legacy_reevaluation(force_without_approval_rules:)
      params = force_without_approval_rules ? { 'force_without_approval_rules' => true } : {}

      expect(Security::UnenforceablePolicyRulesNotificationWorker)
        .to receive(:perform_async).with(gated_merge_request.id, params)
      expect(Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker)
        .to receive(:perform_async).with(gated_merge_request.id)
    end

    before do
      sweep
      # The evaluation the first sweep enqueued found a violation
      violation.update!(status: :failed)
    end

    it 'creates the merge request rule with a running violation on the first sweep', :aggregate_failures do
      Security::ScanResultPolicyViolation.delete_all
      ApprovalMergeRequestRule.where(merge_request: gated_merge_request).delete_all

      expect_reevaluation

      sweep

      expect(merge_request_rule).to have_attributes(approvals_required: 1, severity_levels: %w[high])
      expect(violation).to be_running
    end

    context 'when nothing changed' do
      it 'does not write, re-evaluate or reset the failed violation', :aggregate_failures do
        expect_no_reevaluation

        expect(write_statements).to be_empty
        expect(violation).to be_failed
      end

      it 'reads the approver IDs from the join tables without joining users or groups' do
        queries = ActiveRecord::QueryRecorder.new { sweep }.log

        expect(queries.grep(/JOIN "approval_merge_request_rules_(?:users|groups)"/)).to be_empty
      end

      context 'when the evaluation passed' do
        before do
          violation.destroy!
          merge_request_rule.update_column(:approvals_required, 0)
        end

        it 'keeps the rule zeroed and does not re-evaluate', :aggregate_failures do
          expect_no_reevaluation

          expect(write_statements).to be_empty
          expect(merge_request_rule.approvals_required).to eq(0)
          expect(violation).to be_nil
        end
      end

      context 'when the violation is still running' do
        before do
          violation.update!(status: :running)
        end

        it 're-evaluates the merge request' do
          expect_reevaluation

          sweep
        end
      end
    end

    shared_examples 're-evaluates the changed merge request' do |expected_attributes|
      it 'rewrites the rule, resets the violation and re-evaluates', :aggregate_failures do
        expect_reevaluation

        sweep

        expect(merge_request_rule).to have_attributes(expected_attributes.call(gated_project_rule))
        expect(violation).to be_running
      end
    end

    context 'when there is no violation but approvals_required was not zeroed' do
      before do
        violation.destroy!
      end

      it 're-evaluates the merge request', :aggregate_failures do
        expect_reevaluation

        expect(write_statements).not_to be_empty
        expect(violation).to be_running
      end
    end

    context 'when approvals_required changed' do
      before do
        gated_project_rule.update!(approvals_required: 2)
      end

      it_behaves_like 're-evaluates the changed merge request', ->(_) { { approvals_required: 2 } }
    end

    context 'when the user approvers changed' do
      before do
        gated_project_rule.update!(users: [create(:user)])
      end

      it_behaves_like 're-evaluates the changed merge request', ->(rule) { { user_ids: rule.user_ids } }
    end

    context 'when the group approvers changed' do
      before do
        gated_project_rule.update!(groups: [create(:group)])
      end

      it_behaves_like 're-evaluates the changed merge request', ->(rule) { { group_ids: rule.group_ids } }
    end

    context 'when a rule attribute changed' do
      before do
        gated_project_rule.update!(severity_levels: %w[critical])
      end

      it_behaves_like 're-evaluates the changed merge request', ->(_) { { severity_levels: %w[critical] } }
    end

    context 'when the merge request rule lost its source' do
      before do
        ApprovalMergeRequestRuleSource.where(approval_merge_request_rule: merge_request_rule).delete_all
      end

      it_behaves_like 're-evaluates the changed merge request', ->(rule) { { approval_project_rule: rule } }
    end

    context 'when the rule no longer applies and is deleted from the merge request' do
      before do
        gated_protected_branch.destroy!
      end

      it 'deletes the rule and re-evaluates without approval rules', :aggregate_failures do
        expect_reevaluation

        sweep

        expect(gated_merge_request.approval_rules.report_approver).to be_empty
        expect(violation).to be_nil
      end
    end

    context 'when the caller changed state the rules do not show, such as a policy read' do
      it 'resets the violation and re-evaluates every merge request', :aggregate_failures do
        expect_reevaluation

        sweep(reevaluate_all_merge_requests: true)

        expect(violation).to be_running
      end
    end

    context 'when approval_policy_sync_single_evaluation_job is disabled' do
      before do
        stub_feature_flags(approval_policy_sync_single_evaluation_job: false)
      end

      it 'does not re-evaluate an unchanged merge request' do
        expect_no_reevaluation

        sweep
      end

      context 'when approvals_required changed' do
        before do
          gated_project_rule.update!(approvals_required: 2)
        end

        it 're-evaluates with the per-step jobs, not forced' do
          expect_legacy_reevaluation(force_without_approval_rules: false)

          sweep
        end
      end

      context 'when the rule no longer applies and is deleted from the merge request' do
        before do
          gated_protected_branch.destroy!
        end

        it 're-evaluates with the per-step jobs, forced' do
          expect_legacy_reevaluation(force_without_approval_rules: true)

          sweep
        end
      end
    end

    context 'when approval_policy_sync_skip_unchanged_merge_requests is disabled' do
      before do
        stub_feature_flags(approval_policy_sync_skip_unchanged_merge_requests: false)
      end

      it 'rewrites, resets and re-evaluates an unchanged merge request', :aggregate_failures do
        expect_reevaluation

        expect(write_statements).not_to be_empty
        expect(violation).to be_running
      end
    end
  end
end
