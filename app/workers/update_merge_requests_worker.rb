# frozen_string_literal: true

class UpdateMergeRequestsWorker # rubocop:disable Scalability/IdempotentWorker
  include ApplicationWorker

  data_consistency :sticky

  sidekiq_options retry: 3

  feature_category :code_review_workflow
  urgency :high
  worker_resource_boundary :cpu
  weight 3
  loggable_arguments 2, 3, 4

  # The worker limit on GitLab.com is far above any one group's normal load, so the share has to be
  # this small to bind a group that floods the worker. Other groups rarely reach it.
  concurrency_limit_scope(:root_namespace, max_percentage: 0.04,
    enabled: -> { Feature.enabled?(:update_merge_requests_worker_concurrency_limit_scope, :instance) })

  def perform(project_id, user_id, oldrev, newrev, ref, params = {})
    Gitlab::QueryLimiting.disable!('https://gitlab.com/gitlab-org/gitlab/-/issues/24907')

    project = Project.find_by_id(project_id)
    return unless project

    user = User.find_by_id(user_id)
    return unless user

    push_options = params.with_indifferent_access[:push_options]
    gitaly_context = params.with_indifferent_access[:gitaly_context]

    service = MergeRequests::RefreshService
      .new(project: project, current_user: user, params: { push_options: push_options, gitaly_context: gitaly_context })
    service.execute(oldrev, newrev, ref)

    log_hash_metadata_on_done(service.refresh_stats)
  end
end
