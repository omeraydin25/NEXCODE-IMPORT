# frozen_string_literal: true

module Vulnerabilities
  # A resolution of a vulnerability that is still under way: a live session of the
  # resolve_sast_vulnerability flow, or an open merge request that a resolution opened.
  class ResolutionInProgress
    include ::Gitlab::Utils::StrongMemoize

    # The statuses that stuck-session cleanup drops, so a stuck session cannot hold the vulnerability forever.
    LIVE_STATUSES = %i[created running].freeze
    # Bounds the IN list sent to the other database (triggered workflows and sessions can't be joined).
    # A live session started outside the guard (flag off, before rollout) can sit behind more newer
    # runs than this, and is then missed until it finishes.
    RECENT_RUNS_LIMIT = 10

    # @param finding [Vulnerabilities::Finding] the finding of the vulnerability that resolution sessions link to
    def initialize(finding)
      @finding = finding
    end

    # @return [Boolean]
    def exists?
      workflow.present? || merge_request.present?
    end

    # @return [Ai::DuoWorkflows::Workflow, nil] the latest live resolution session
    def workflow
      workflow_ids = on_primary(::Vulnerabilities::TriggeredWorkflow) do
        finding.triggered_workflows
          .with_workflow_name(:resolve_sast_vulnerability)
          .order_by_created_at_desc
          .limit(RECENT_RUNS_LIMIT)
          .pluck(:workflow_id)
      end
      return if workflow_ids.empty?

      on_primary(::Ai::DuoWorkflows::Workflow) do
        ::Ai::DuoWorkflows::Workflow.id_in(workflow_ids).with_status(*LIVE_STATUSES).order(id: :desc).first
      end
    end
    strong_memoize_attr :workflow

    # @return [MergeRequest, nil] the latest open merge request that a resolution opened
    def merge_request
      merge_request_ids = on_primary(::Vulnerabilities::MergeRequestLink) do
        ::Vulnerabilities::MergeRequestLink
          .by_vulnerability(finding.vulnerability_id)
          .created_by_ai_workflow
          .limit(::Vulnerabilities::MergeRequestLink::MAX_MERGE_REQUEST_LINKS_PER_VULNERABILITY)
          .pluck(:merge_request_id)
      end
      return if merge_request_ids.empty?

      on_primary(::MergeRequest) { ::MergeRequest.id_in(merge_request_ids).opened.order(id: :desc).first }
    end
    strong_memoize_attr :merge_request

    private

    attr_reader :finding

    # @note A request that started a session a moment ago may not have reached the replicas yet.
    # @param model [Class] the model whose database to read from its primary
    # @return [Object] the block's value
    def on_primary(model, &)
      ::Gitlab::Database::LoadBalancing::SessionMap.current(model.load_balancer).use_primary(&)
    end
  end
end
