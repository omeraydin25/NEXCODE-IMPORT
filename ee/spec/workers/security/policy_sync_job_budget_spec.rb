# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Security policy sync job budget', :clean_gitlab_redis_queues, :clean_gitlab_redis_queues_metadata,
  :clean_gitlab_redis_shared_state, :clean_gitlab_redis_concurrency_limit,
  feature_category: :security_policy_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, developers: user) }
  # Outside the group, so the policy project is not one of the synced projects.
  let_it_be(:policy_project) { create(:project, group: create(:group)) }
  let_it_be(:projects) do
    create_list(:project, 3, group: group).each do |project|
      create(:protected_branch, project: project, name: 'master')

      2.times do |i|
        create(:merge_request, :skip_diff_creation, :opened, source_project: project, target_project: project,
          source_branch: "feature-#{i}", target_branch: 'master', author: user)
      end
    end
  end

  let_it_be(:merge_requests) { MergeRequest.where(target_project: projects).to_a }
  let_it_be(:configuration) do
    create(:security_orchestration_policy_configuration, :namespace,
      namespace: group, security_policy_management_project: policy_project)
  end

  let(:base_policies) do
    Array.new(3) do |i|
      build(:approval_policy, name: "budget-policy-#{i}", branches: ['master'],
        actions: [{ type: 'require_approval', approvals_required: 1, role_approvers: ['owner'] }])
    end
  end

  before do
    stub_licensed_features(security_orchestration_policies: true)
    stub_policies(base_policies)
  end

  # Exact counts as measured on master: a change that adds or cuts work updates its row.
  # `evaluated` is a lower bound on merge requests that get an evaluation job, so a fail-open change fails.
  # The skip and the single job lower the counts, so the flag-off context below pins the default path.
  where(:scenario, :project_jobs, :merge_request_jobs, :pipeline_jobs, :listed_jobs, :writes, :locks, :evaluated,
    :discarded) do
    :create                       | 9  | 24 | 0 | 39 | 114 | 36 | 6 | 0
    :noop                         | 0  | 0  | 0 | 1  | 0   | 0  | 0 | 0
    :update_one_action            | 9  | 0  | 0 | 14 | 4   | 12 | 0 | 0
    :update_all_actions           | 15 | 0  | 0 | 20 | 12  | 36 | 0 | 0
    :approvers_role_to_users      | 15 | 24 | 0 | 44 | 93  | 36 | 6 | 0
    :approvers_with_head_pipeline | 15 | 24 | 3 | 47 | 93  | 36 | 6 | 0
    :reorder                      | 6  | 0  | 0 | 11 | 30  | 30 | 0 | 0
    :scope_change                 | 3  | 6  | 0 | 14 | 14  | 8  | 2 | 0
    :rule_idx_failure             | 6  | 12 | 0 | 23 | 70  | 12 | 6 | 3
    :force_resync                 | 6  | 12 | 0 | 22 | 183 | 36 | 6 | 0
    :protected_branch_event       | 15 | 24 | 0 | 40 | 63  | 36 | 6 | 0
  end

  shared_examples 'stays within the budget' do
    it 'bounds jobs and policy writes, evaluates every merge request and reaches the end state',
      :aggregate_failures do
      result = run_scenario(scenario)

      expect_within_budget(result)
      expect_end_state(scenario, result)
    end
  end

  with_them do
    it_behaves_like 'stays within the budget'
  end

  # Specs turn every flag on, so the rows above measure the skip and the single evaluation job.
  # This context keeps the budget of the default. `noop` runs no jobs either way, so it is not repeated.
  context 'when the skip and single evaluation job flags are turned off' do
    before do
      stub_feature_flags(approval_policy_sync_skip_unchanged_merge_requests: false,
        approval_policy_sync_single_evaluation_job: false)
    end

    where(:scenario, :project_jobs, :merge_request_jobs, :pipeline_jobs, :listed_jobs, :writes, :locks, :evaluated,
      :discarded) do
      :create                       | 9  | 42 | 0 | 57 | 114 | 36 | 6 | 0
      :update_one_action            | 9  | 24 | 0 | 38 | 28  | 12 | 6 | 0
      :update_all_actions           | 15 | 42 | 0 | 62 | 66  | 36 | 6 | 0
      :approvers_role_to_users      | 15 | 42 | 0 | 62 | 93  | 36 | 6 | 0
      :approvers_with_head_pipeline | 15 | 41 | 3 | 64 | 93  | 36 | 6 | 0
      :reorder                      | 6  | 42 | 0 | 53 | 72  | 30 | 6 | 0
      :scope_change                 | 3  | 26 | 0 | 34 | 30  | 8  | 6 | 0
      :rule_idx_failure             | 6  | 24 | 0 | 35 | 70  | 12 | 6 | 3
      :force_resync                 | 6  | 24 | 0 | 34 | 183 | 36 | 6 | 0
      :protected_branch_event       | 15 | 42 | 0 | 58 | 63  | 36 | 6 | 0
    end

    with_them do
      it_behaves_like 'stays within the budget'
    end
  end

  def worker_kinds
    # Only these workers run in the drain and count. A new :security_policy_management worker fails the drain
    # until it is added here; other unlisted workers are skipped, so other teams' changes cannot move the counts.
    {
      'Security::SyncScanPoliciesWorker' => :configuration,
      'Security::PersistSecurityPoliciesWorker' => :configuration,
      'Security::SyncPolicyWorker' => :configuration,
      'Security::SyncPolicyEventWorker' => :configuration,
      'Security::SyncPolicyConfigurationWorker' => :configuration,
      'Security::CollectPoliciesLimitAuditEventsWorker' => :configuration,
      'Security::ScanResultPolicies::AuditWarnModeGroupProtectedBranchesOverridesWorker' => :configuration,
      'Security::ScanResultPolicies::AuditWarnModeGroupProtectedBranchesOverridesGroupWorker' => :configuration,
      'Security::SyncProjectPolicyWorker' => :project,
      'Security::SyncProjectPoliciesWorker' => :project,
      'Security::ScanResultPolicies::SyncMergeRequestsForProjectWorker' => :project,
      'ComplianceManagement::Standards::Gitlab::AtLeastTwoApprovalsWorker' => :project,
      'ComplianceManagement::Standards::Soc2::AtLeastOneNonAuthorApprovalWorker' => :project,
      'Security::ScanResultPolicies::EvaluateMergeRequestWorker' => :merge_request,
      'Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker' => :merge_request,
      'Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker' => :merge_request,
      'Security::UnenforceablePolicyRulesNotificationWorker' => :merge_request,
      'Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker' => :merge_request,
      'Security::GeneratePolicyViolationCommentWorker' => :merge_request,
      'Ci::SyncReportsToReportApprovalRulesWorker' => :pipeline,
      'Security::ScanResultPolicies::SyncFindingsToApprovalRulesWorker' => :pipeline
    }
  end

  def evaluation_workers
    # Workers that evaluate one merge request's policy rules, taking its id as the first argument.
    %w[
      Security::ScanResultPolicies::EvaluateMergeRequestWorker
      Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker
      Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker
      Security::UnenforceablePolicyRulesNotificationWorker
      Security::ScanResultPolicies::UnblockFailOpenApprovalRulesWorker
    ]
  end

  def policy_tables
    %w[
      security_policies approval_policy_rules approval_project_rules approval_project_rules_users
      approval_project_rules_groups approval_project_rules_protected_branches approval_merge_request_rules
      approval_merge_request_rules_users approval_merge_request_rules_groups approval_merge_request_rule_sources
      approval_merge_request_rules_approved_approvers scan_result_policies scan_result_policy_violations
      approval_policy_rule_project_links security_policy_project_links approval_policy_merge_request_bypass_events
    ]
  end

  def run_scenario(scenario)
    return sync! if scenario == :create

    create_head_pipeline if scenario == :approvers_with_head_pipeline
    sync!

    case scenario
    when :noop
      sync!
    when :update_one_action
      resync(change_policies(0) { |policy| with_action(policy, approvals_required: 2, role_approvers: ['owner']) })
    when :update_all_actions
      resync(change_policies { |policy| with_action(policy, approvals_required: 2, role_approvers: ['owner']) })
    when :approvers_role_to_users, :approvers_with_head_pipeline
      # A large instance's fan-out came from this change: named users replaced role approvers on every policy.
      resync(change_policies { |policy| with_action(policy, user_approvers_ids: [user.id]) })
    when :reorder
      resync(base_policies.values_at(1, 0, 2))
    when :scope_change
      excluded = { projects: { excluding: [{ id: projects.first.id }] } }
      resync(change_policies(0) { |policy| policy.merge(policy_scope: excluded) })
    when :rule_idx_failure
      fail_first_sync_per_project
      resync(change_policies(0) { |policy| with_action(policy, approvals_required: 2, role_approvers: ['owner']) })
    when :force_resync
      sync!(Security::SecurityOrchestrationPolicies::SyncReason.to_params(:force_resync))
    when :protected_branch_event
      Gitlab::EventStore.publish(Repositories::ProtectedBranchCreatedEvent.new(
        data: { protected_branch_id: non_existing_record_id, parent_id: group.id, parent_type: 'group' }
      ))
      drain
    else
      raise ArgumentError, "Unknown scenario #{scenario.inspect}"
    end
  end

  def expect_end_state(scenario, result)
    case scenario
    when :update_one_action, :rule_idx_failure
      expect(project_rules.pluck(:approvals_required).tally).to eq(1 => 6, 2 => 3)
    when :update_all_actions
      expect(project_rules.pluck(:approvals_required)).to all(eq(2))
    when :approvers_role_to_users
      expect_approvers([user.id])
    when :approvers_with_head_pipeline
      expect_approvers([user.id])
      expect(result[:args]['Ci::SyncReportsToReportApprovalRulesWorker']).to include([head_pipeline_id])
    when :reorder
      expect(policy_names_by_index).to eq(%w[budget-policy-1 budget-policy-0 budget-policy-2])
    when :scope_change
      expect(project_rules.where(project: projects.first).count).to eq(2)
    end

    expect(project_rules.count).to eq({ scope_change: 8 }.fetch(scenario, 9))
    expect(merge_request_rules.count).to eq({ scope_change: 16 }.fetch(scenario, 18))
    expect_no_running_violations unless scenario == :noop
  end

  def expect_approvers(user_ids)
    expect(project_rules.preload(:users).map { |rule| rule.users.map(&:id) }).to all(eq(user_ids))
    expect(merge_request_rules.preload(:users).map { |rule| rule.users.map(&:id) }).to all(eq(user_ids))
  end

  def policy_names_by_index
    Security::Policy.where(security_orchestration_policy_configuration: configuration).order(:policy_index).pluck(:name)
  end

  def expect_within_budget(result)
    budget = { project_jobs:, merge_request_jobs:, pipeline_jobs:, listed_jobs:, writes:, locks: }
    actual = measure(result)
    message = -> { "#{scenario}: measured #{actual}, budget #{budget}\n#{report(result)}" }

    aggregate_failures do
      budget.each { |column, expected| expect(actual[column]).to eq(expected), message }
      expect(actual[:evaluated]).to be >= evaluated, message
      expect(actual[:project_jobs]).to be_positive, message unless scenario == :noop
      expect(result[:discarded].values.sum).to eq(discarded), message
    end
  end

  def expect_no_running_violations
    violations = Security::ScanResultPolicyViolation.where(merge_request_id: merge_requests.map(&:id))

    expect(violations.running).to be_empty
  end

  def project_rules
    ApprovalProjectRule.where(project: projects)
  end

  def merge_request_rules
    ApprovalMergeRequestRule.where(merge_request_id: merge_requests.map(&:id))
  end

  def stub_policies(policies)
    allow_next_found_instance_of(Security::OrchestrationPolicyConfiguration) do |instance|
      allow(instance).to receive_messages(policy_hash: { approval_policy: policies }, policy_last_updated_by: user)
    end
  end

  def resync(policies)
    stub_policies(policies)
    sync!
  end

  def change_policies(indexes = 0..2)
    base_policies.map.with_index { |policy, i| Array(indexes).include?(i) ? yield(policy.deep_dup) : policy }
  end

  def with_action(policy, **action)
    policy.merge(actions: [{ type: 'require_approval', approvals_required: 1 }.merge(action)])
  end

  def fail_first_sync_per_project
    # Mimics "Rule idx has already been taken": each project's first sync raises, and the worker's retry block
    # enqueues a resync that repairs it.
    failed = Set.new
    allow(Security::SecurityOrchestrationPolicies::SyncProjectService).to receive(:new).and_wrap_original do |m, **args|
      m.call(**args).tap do |service|
        allow(service).to receive(:execute).and_raise(ActiveRecord::RecordInvalid) if failed.add?(args[:project].id)
      end
    end
  end

  def create_head_pipeline
    merge_request = merge_requests.first
    diff = create(:merge_request_diff, merge_request: MergeRequest.find(merge_request.id), importing: true)
    pipeline = create(:ci_pipeline, :success, project: Project.find(merge_request.project_id),
      ref: merge_request.source_branch, sha: diff.head_commit_sha)

    MergeRequest.id_in(merge_request.id).update_all(latest_merge_request_diff_id: diff.id,
      head_pipeline_id: pipeline.id)
  end

  def head_pipeline_id
    MergeRequest.find(merge_requests.first.id).head_pipeline_id
  end

  def sync!(params = {})
    Sidekiq::Queues.clear_all
    Security::SyncScanPoliciesWorker.perform_async(configuration.id, params)
    drain
  end

  def drain
    result = Hash.new { |hash, key| hash[key] = Hash.new(0) }
    result[:args] = Hash.new { |hash, key| hash[key] = [] }
    errors = []
    current_job = nil

    subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
      count_query(result, payload[:sql], current_job) if current_job && !payload[:cached] && payload[:name] != 'SCHEMA'
    end

    # The test N+1 guard raises inside the heavier jobs. This spec bounds the writes itself.
    Gitlab::QueryLimiting.with_suppressed_globally do
      until (jobs = Sidekiq::Queues.jobs_by_queue.values.flatten).empty?
        Sidekiq::Queues.clear_all

        jobs.each do |job|
          name = job['class']
          next unless listed_worker?(name, result)

          result[:jobs][name] += 1
          result[:args][name] << job['args']
          raise 'More than 5,000 jobs in one drain' if result[:jobs].values.sum > 5_000

          current_job = name
          run_job(name.constantize, job, result, errors)
          current_job = nil
        end
      end
    end

    raise "Jobs failed in the drain:\n#{errors.join("\n")}" if errors.any?

    result
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber) if subscriber
  end

  def listed_worker?(name, result)
    return true if worker_kinds.key?(name)

    klass = name.safe_constantize
    if klass.respond_to?(:get_feature_category) && klass.get_feature_category == :security_policy_management
      raise "#{name} is not in worker_kinds. Classify it and give it a budget."
    end

    result[:skipped][name] += 1
    false
  end

  def run_job(klass, job, result, errors)
    klass.process_job(job)
  rescue StandardError => e
    # Sidekiq asks the worker's retry block first, which can discard the failed job.
    if klass.sidekiq_retry_in_block&.call(job.fetch('retry_count', 0), e, job) == :discard
      result[:discarded][klass.name] += 1
    else
      errors << "#{klass.name}: #{e.class}: #{e.message.truncate(200)}"
    end
  end

  def count_query(result, sql, job)
    write_table = sql[/\A\s*(?:WITH\b.*?\)\s*)?(?:INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+"?(\w+)"?/im, 1]
    lock_table = sql[/\A\s*SELECT\b.*?\bFROM\s+"?(\w+)"?.*\bFOR\s+(?:(?:NO\s+)?KEY\s+)?(?:UPDATE|SHARE)\b/im, 1]

    if write_table
      result[policy_tables.include?(write_table) ? :writes : :other_writes]["#{job} #{write_table}"] += 1
    elsif lock_table
      result[policy_tables.include?(lock_table) ? :locks : :other_locks]["#{job} #{lock_table}"] += 1
    end
  end

  def measure(result)
    jobs_by_kind = result[:jobs].each_with_object(Hash.new(0)) { |(name, n), sum| sum[worker_kinds[name]] += n }
    pipeline_ids = result[:args]['Ci::SyncReportsToReportApprovalRulesWorker'].map(&:first)
    evaluated_ids = evaluation_workers.flat_map { |name| result[:args][name].map(&:first) } +
      MergeRequest.where(head_pipeline_id: pipeline_ids).pluck(:id)

    {
      project_jobs: jobs_by_kind[:project],
      merge_request_jobs: jobs_by_kind[:merge_request],
      pipeline_jobs: jobs_by_kind[:pipeline],
      listed_jobs: result[:jobs].values.sum,
      writes: result[:writes].values.sum,
      locks: result[:locks].values.sum,
      evaluated: evaluated_ids.uniq.size
    }
  end

  def report(result)
    %i[jobs discarded skipped writes locks other_writes other_locks].flat_map do |section|
      result[section].sort.map { |name, count| format('  %-12s %-100s %d', section, name, count) }
    end.join("\n")
  end
end
