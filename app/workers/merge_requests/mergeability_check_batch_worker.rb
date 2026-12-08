# frozen_string_literal: true

module MergeRequests
  class MergeabilityCheckBatchWorker
    include ApplicationWorker
    include Gitlab::Utils::StrongMemoize

    data_consistency :sticky

    sidekiq_options retry: 3

    feature_category :code_review_workflow
    worker_resource_boundary :cpu
    idempotent!

    # Each job checks up to 100 merge requests, so cap each top-level group at 10% of the worker
    # limit, above the busiest group's peak on GitLab.com.
    concurrency_limit_scope(:root_namespace, max_percentage: 0.1,
      enabled: -> { Feature.enabled?(:mergeability_check_concurrency_limit_scope, :instance) })

    def logger
      @logger ||= Sidekiq.logger
    end

    def perform(merge_request_ids, user_id)
      user = User.find_by_id(user_id)
      return unless user

      # rubocop: disable CodeReuse/ActiveRecord -- doesn't seem useful to move to model
      merge_requests = MergeRequest.id_in(merge_request_ids).preload(
        target_project: [
          :project_feature,
          :project_namespace,
          { namespace: :namespace_settings_with_ancestors_inherited_settings }
        ]
      )
      # rubocop: enable CodeReuse/ActiveRecord

      projects = merge_requests.map(&:target_project).uniq

      Preloaders::ProjectPolicyPreloader.new(projects, user).execute

      allowed_merge_requests = merge_requests.reject do |merge_request|
        merge_request.skip_mergeability_check? || merge_status_recheck_not_allowed?(merge_request.project, user)
      end

      allowed_merge_requests.each do |merge_request|
        # Each check marks its merge request once it holds the lease.
        result = merge_request.check_mergeability(mark_as_checking: true)

        next unless result&.error?

        payload = {
          worker: self.class.name,
          message: "Failed to check mergeability of merge request: #{result.message}",
          merge_request_id: merge_request.id
        }

        if result.reason.in?(MergeabilityCheckService::EXPECTED_ERROR_REASONS)
          logger.info(**payload)
        else
          logger.error(**payload)
        end
      end
    end

    private

    def merge_status_recheck_not_allowed?(project, user)
      strong_memoize_with(:merge_status_recheck_not_allowed, project.id, user.id) do
        !Ability.allowed?(user, :update_merge_request, project)
      end
    end
  end
end
