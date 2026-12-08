# frozen_string_literal: true

class MergeRequestMergeabilityCheckWorker
  include ApplicationWorker

  data_consistency :sticky, feature_flag: :mergeability_check_worker_sticky

  sidekiq_options retry: 3

  feature_category :code_review_workflow
  idempotent!

  # One push re-arms a check for every open merge request on the branch, so cap each top-level
  # group at 15% of the worker limit, above the busiest group's peak on GitLab.com.
  concurrency_limit_scope(:root_namespace, max_percentage: 0.15,
    enabled: -> { Feature.enabled?(:mergeability_check_concurrency_limit_scope, :instance) })

  def logger
    @logger ||= Sidekiq.logger
  end

  def perform(merge_request_id)
    merge_request = MergeRequest.find_by_id(merge_request_id)

    unless merge_request
      logger.error(worker: self.class.name, message: "Failed to find merge request", merge_request_id: merge_request_id)
      return
    end

    # Before marking it checking: the check would never run to clear that status.
    return if merge_request.skip_mergeability_check?

    # Only with mergeability_check_worker_sticky can the job read from a replica.
    from_replica = !::Gitlab::Database::LoadBalancing::SessionMap.current(MergeRequest.load_balancer).use_primary?

    # The check marks it once it holds the lease (see MergeabilityCheckService#check_running?).
    service = ::MergeRequests::MergeabilityCheckService.new(merge_request)
    result = service.execute(recheck: false, retry_lease: false, mark_as_checking: true, from_replica: from_replica)

    outcome = service.merge_head_diff_outcome
    log_extra_metadata_on_done(:merge_head_diff_outcome, outcome) if outcome

    return unless result.error?

    payload = Gitlab::ApplicationContext.current.merge(
      worker: self.class.name,
      message: "Failed to check mergeability of merge request: #{result.message}",
      merge_request_id: merge_request_id)

    if result.reason.in?(::MergeRequests::MergeabilityCheckService::EXPECTED_ERROR_REASONS)
      logger.info(**payload)
    else
      logger.error(**payload)
    end
  end
end
