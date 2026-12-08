# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::EvaluateMergeRequestService, :clean_gitlab_redis_shared_state, feature_category: :security_policy_management do
  let_it_be(:project, freeze: false) { create(:project, :repository) }
  let_it_be_with_reload(:merge_request) { create(:ee_merge_request, source_project: project) }

  let(:service) { described_class.new(merge_request_id: merge_request.id) }

  before do
    stub_licensed_features(security_orchestration_policies: true)
  end

  def hold_lease(step)
    Gitlab::ExclusiveLease
      .new("security_policy_mr_evaluation:#{step}:#{merge_request.id}", timeout: 1.minute)
      .try_obtain
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    let(:step_services) do
      {
        sync_any_merge_request_rules: Security::ScanResultPolicies::SyncAnyMergeRequestRulesService,
        sync_preexisting_states: Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesService,
        update_license_approvals: Security::ScanResultPolicies::UpdateLicenseApprovalsService,
        notify_unenforceable_rules: Security::UnenforceablePolicyRulesNotificationService,
        unblock_fail_open_rules: Security::ScanResultPolicies::UnblockFailOpenApprovalRulesService
      }
    end

    let(:executed) { [] }

    # Every step applies: commit rules, a scan_finding rule, policies licensed and no head pipeline
    let_it_be(:commits_policy_read) { create(:scan_result_policy_read, :targeting_commits, project: project) }
    let_it_be(:scan_finding_rule) { create(:report_approver_rule, :scan_finding, merge_request: merge_request) }

    def stub_step_services(&on_execute)
      step_services.each do |name, klass|
        allow_next_instance_of(klass) do |instance|
          allow(instance).to receive(:execute) do
            executed << name
            on_execute&.call(name)
          end
        end
      end
    end

    it 'runs every step in the order the policy sync enqueued them', :aggregate_failures do
      stub_step_services

      expect(execute.payload).to eq(ran: described_class::STEPS, skipped: [], busy: [])
      expect(executed).to eq(step_services.keys)
    end

    it 'forces the primary only for the steps whose jobs used data_consistency :always' do
      use_primary = {}
      stub_step_services do |name|
        use_primary[name] =
          ::Gitlab::Database::LoadBalancing::SessionMap.current(MergeRequest.load_balancer).use_primary?
      end
      ::Gitlab::Database::LoadBalancing::SessionMap.clear_session

      execute

      expect(use_primary).to eq(
        sync_any_merge_request_rules: true,
        sync_preexisting_states: true,
        update_license_approvals: true,
        notify_unenforceable_rules: false,
        unblock_fail_open_rules: false
      )
    end

    it 'holds the step lease while the step syncs, so the legacy workers cannot run it concurrently' do
      held = {}
      stub_step_services do |name|
        step = name == :update_license_approvals ? :sync_preexisting_states : name
        held[name] = !Security::ScanResultPolicies::MergeRequestEvaluationLease.with_lease(step, merge_request.id) { nil }
      end

      execute

      expect(held).to eq(
        sync_any_merge_request_rules: true,
        sync_preexisting_states: true,
        update_license_approvals: true,
        notify_unenforceable_rules: false,
        unblock_fail_open_rules: false
      )
    end

    describe 'step conditions, evaluated when the job runs' do
      before do
        stub_step_services
      end

      context 'without approval policy rules targeting commits' do
        before do
          Security::ScanResultPolicyRead.where(id: commits_policy_read.id).delete_all
        end

        it 'skips syncing any_merge_request rules' do
          expect(execute.payload[:skipped]).to eq([:sync_any_merge_request_rules])
        end
      end

      context 'without scan_finding or license_scanning rules on the merge request' do
        before do
          ApprovalMergeRequestRule.where(id: scan_finding_rule.id).delete_all
        end

        it 'skips syncing pre-existing states' do
          expect(execute.payload[:skipped]).to eq([:sync_preexisting_states])
        end
      end

      context 'without security policies licensed' do
        before do
          stub_licensed_features(security_orchestration_policies: false)
        end

        it 'skips the unenforceable rules notification' do
          expect(execute.payload[:skipped]).to eq([:notify_unenforceable_rules])
        end
      end

      # Stricter than the legacy job, which unblocked even when a pipeline appeared after the enqueue
      context 'with a head pipeline' do
        before do
          create(:ee_ci_pipeline, project: project, ref: merge_request.source_branch,
            sha: merge_request.diff_head_sha, merge_requests_as_head_pipeline: [merge_request])
        end

        it 'skips unblocking fail-open rules' do
          expect(execute.payload[:skipped]).to eq([:unblock_fail_open_rules])
        end
      end

      context 'when the merge request no longer exists' do
        let(:service) { described_class.new(merge_request_id: non_existing_record_id) }

        it 'skips every step', :aggregate_failures do
          expect(execute.payload[:skipped]).to eq(described_class::STEPS)
          expect(executed).to be_empty
        end
      end

      context 'when the merge request is deleted while the step waits for its lease' do
        before do
          stub_step_services
          allow(MergeRequest).to receive(:find_by_id).and_return(merge_request, nil)
        end

        it 'does not run the step', :aggregate_failures do
          expect(execute.payload[:ran]).to eq([:sync_any_merge_request_rules])
          expect(executed).to be_empty
        end
      end
    end

    describe 'step failures' do
      let(:sync_error) { ActiveRecord::QueryCanceled.new('statement timeout') }
      let(:notification_error) { ArgumentError.new('notification') }

      it 'runs the remaining steps, tracks the error and raises it without enqueueing a fallback job',
        :aggregate_failures do
        stub_step_services { |name| raise sync_error if name == :sync_preexisting_states }

        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(sync_error, step: :sync_preexisting_states, merge_request_id: merge_request.id)
        expect(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker).not_to receive(:perform_async)
        expect(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker).not_to receive(:perform_in)

        expect { execute }.to raise_error(sync_error)
        expect(executed).to eq(%i[sync_any_merge_request_rules sync_preexisting_states notify_unenforceable_rules
          unblock_fail_open_rules])
      end

      it 'tracks every failed step and raises the first error', :aggregate_failures do
        stub_step_services do |name|
          raise sync_error if name == :sync_preexisting_states
          raise notification_error if name == :notify_unenforceable_rules
        end

        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(sync_error, step: :sync_preexisting_states, merge_request_id: merge_request.id)
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(notification_error, step: :notify_unenforceable_rules, merge_request_id: merge_request.id)

        expect { execute }.to raise_error(sync_error)
        expect(executed.last).to eq(:unblock_fail_open_rules)
      end
    end

    context 'when a legacy worker holds a step lease' do
      before do
        stub_step_services
        hold_lease(:sync_any_merge_request_rules)
      end

      it 'reports the step as busy without running it and runs the other steps', :aggregate_failures do
        expect(execute.payload).to eq(
          ran: %i[sync_preexisting_states notify_unenforceable_rules unblock_fail_open_rules],
          skipped: [],
          busy: [:sync_any_merge_request_rules]
        )
        expect(executed).not_to include(:sync_any_merge_request_rules)
      end
    end

    # A push enqueues the legacy worker while this job evaluates the commits it read before the push
    context 'when a push syncs the merge request while the step runs' do
      let(:legacy_worker) { Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker }

      it 'makes the push job wait and evaluate after this step, so the fresher read writes last',
        :aggregate_failures do
        evaluations = []
        allow_next_instance_of(Security::ScanResultPolicies::SyncAnyMergeRequestRulesService) do |instance|
          allow(instance).to receive(:execute) do
            evaluations << :started
            legacy_worker.new.perform(merge_request.id) if evaluations.one?
            evaluations << :finished
          end
        end
        allow(legacy_worker).to receive(:perform_in)

        execute

        expect(evaluations).to eq(%i[started finished])
        expect(legacy_worker).to have_received(:perform_in)
          .with(Security::ScanResultPolicies::MergeRequestEvaluationLease::BUSY_RETRY_DELAY, merge_request.id)

        legacy_worker.new.perform(merge_request.id)

        expect(evaluations).to eq(%i[started finished started finished])
      end
    end
  end

  # The legacy jobs and this service run the same services. This compares their end state through a real
  # policy sync: one sweep, then each per-merge-request evaluation job runs in enqueue order.
  describe 'equivalence with the per-merge-request jobs of a policy sync', :clean_gitlab_redis_queues do
    let_it_be(:policy_configuration) { create(:security_orchestration_policy_configuration, project: project) }
    let_it_be(:security_policy) do
      create(:security_policy, security_orchestration_policy_configuration: policy_configuration)
    end

    let_it_be(:protected_branch) do
      create(:protected_branch, project: project, name: merge_request.target_branch)
    end

    let(:evaluation_workers) do
      [
        Security::ScanResultPolicies::EvaluateMergeRequestWorker,
        Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker,
        Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker,
        Security::UnenforceablePolicyRulesNotificationWorker,
        Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker
      ]
    end

    def create_policy_rule(rule_trait, report_type, fallback_behavior: {}, **project_rule_attributes)
      policy_rule = create(:approval_policy_rule, rule_trait, security_policy: security_policy)
      create(:approval_policy_rule_project_link, project: project, approval_policy_rule: policy_rule)
      policy_read = create(:scan_result_policy_read, project: project, approval_policy_rule: policy_rule,
        security_orchestration_policy_configuration: policy_configuration, fallback_behavior: fallback_behavior)

      create(:approval_project_rule, report_type,
        project: project, approvals_required: 1, approval_policy_rule: policy_rule,
        scan_result_policy_read: policy_read, security_orchestration_policy_configuration: policy_configuration,
        **project_rule_attributes)
    end

    def evaluated_state(single_evaluation_job:)
      stub_feature_flags(approval_policy_sync_single_evaluation_job: single_evaluation_job)
      comment_jobs = []
      allow(Security::GeneratePolicyViolationCommentWorker).to receive(:perform_async) do |*args|
        comment_jobs << args
      end

      state = nil
      Gitlab::ExclusiveLease.skipping_transaction_check do
        Sidekiq::Worker.skipping_transaction_check do
          ApplicationRecord.transaction(requires_new: true) do
            Security::SecurityOrchestrationPolicies::SyncMergeRequestsService.new(
              project: Project.find(project.id), security_policy: security_policy, reevaluate_all_merge_requests: true
            ).execute
            # Compares end state, not query counts; the replaced jobs run close to the default query limit.
            Gitlab::QueryLimiting.with_suppressed_globally do
              evaluation_workers.each(&:drain)
            end

            state = merge_request_state.merge(comment_jobs: comment_jobs.uniq.sort)
            raise ActiveRecord::Rollback
          end
        end
      end

      Sidekiq::Worker.clear_all
      state
    end

    def merge_request_state
      {
        rules: merge_request.approval_rules.reload.order(:name)
          .map { |rule| rule.slice(:name, :report_type, :approvals_required) },
        violations: Security::ScanResultPolicyViolation.where(merge_request: merge_request).order(:id)
          .map { |violation| violation.slice(:approval_policy_rule_id, :status, :violation_data) }
      }
    end

    shared_examples 'ends in the same state as the per-merge-request jobs' do
      it 'ends in the same state', :aggregate_failures do
        legacy_state = evaluated_state(single_evaluation_job: false)

        expect(legacy_state[:rules]).not_to be_empty
        expect(evaluated_state(single_evaluation_job: true)).to eq(legacy_state)
      end
    end

    context 'with a scan_finding rule on pre-existing vulnerabilities' do
      before do
        create_policy_rule(:scan_finding, :scan_finding,
          scanners: %w[container_scanning], severity_levels: %w[critical], vulnerability_states: %w[detected])
      end

      context 'when no vulnerability matches' do
        it_behaves_like 'ends in the same state as the per-merge-request jobs'
      end

      context 'when a vulnerability matches' do
        before do
          create(:vulnerability, :with_finding, :detected, severity: :critical, report_type: :container_scanning,
            project: project)
        end

        it_behaves_like 'ends in the same state as the per-merge-request jobs'
      end
    end

    context 'with a license_scanning rule on pre-existing licenses' do
      before do
        create_policy_rule(:license_finding, :license_scanning)
      end

      it_behaves_like 'ends in the same state as the per-merge-request jobs'
    end

    context 'with an any_merge_request rule on unsigned commits' do
      before do
        create_policy_rule(:any_merge_request, :any_merge_request)
      end

      it_behaves_like 'ends in the same state as the per-merge-request jobs'
    end

    context 'with a fail-open rule and no pipeline' do
      before do
        create_policy_rule(:scan_finding, :scan_finding, fallback_behavior: { fail: 'open' },
          scanners: %w[container_scanning], severity_levels: %w[critical], vulnerability_states: %w[new_needs_triage])
      end

      it_behaves_like 'ends in the same state as the per-merge-request jobs'
    end

    context 'with an incomplete head pipeline' do
      before do
        create_policy_rule(:scan_finding, :scan_finding,
          scanners: %w[container_scanning], severity_levels: %w[critical], vulnerability_states: %w[new_needs_triage])
        create(:ee_ci_pipeline, :running, project: project, ref: merge_request.source_branch,
          sha: merge_request.diff_head_sha, merge_requests_as_head_pipeline: [merge_request])
      end

      it_behaves_like 'ends in the same state as the per-merge-request jobs'
    end

    context 'when a pipeline is being created' do
      before do
        create_policy_rule(:scan_finding, :scan_finding,
          scanners: %w[container_scanning], severity_levels: %w[critical], vulnerability_states: %w[new_needs_triage])
        allow_next_found_instance_of(MergeRequest) do |instance|
          allow(instance).to receive(:pipeline_creating?).and_return(true)
        end
      end

      it_behaves_like 'ends in the same state as the per-merge-request jobs'
    end
  end
end
