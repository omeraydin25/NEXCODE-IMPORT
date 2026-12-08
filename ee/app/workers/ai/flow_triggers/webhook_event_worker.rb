# frozen_string_literal: true

module Ai
  module FlowTriggers
    # Runs the flow triggers of one webhook event, off the request that fired the hook.
    # The job carries the payload, like WebHookWorker: filters read fields such as `changes` that exist only at
    # event time, so the payload can't be rebuilt from IDs.
    class WebhookEventWorker # rubocop:disable Scalability/IdempotentWorker -- each job can start flow runs
      include ApplicationWorker

      data_consistency :sticky
      feature_category :dap_triggers
      urgency :low
      concurrency_limit -> { 100 }
      defer_on_database_health_signal :gitlab_main_org,
        indicators: ::Gitlab::Database::HealthStatus::GLOBAL_INDICATORS

      # RunService links the service account of each trigger itself. An identity passed through from a flow's
      # request would conflict with it.
      skip_composite_identity_passthrough!

      # Only the IDs and the hook scope. The payload and params can hold private data.
      loggable_arguments 2

      def perform(project_id, user_id, hook_scope, data, params = {})
        hook_scope = hook_scope.to_sym
        return unless ::Ai::FlowTrigger::WEBHOOK_EVENT_TYPES.include?(hook_scope)

        project = ::Project.find_by_id(project_id)
        user = ::User.find_by_id(user_id)
        return unless project && user
        return unless Feature.enabled?(:ai_flow_trigger_webhook_events, project)
        # Before the chaining checks, unlike Ai::CloudEventsFlowTriggerWorker, to skip the parent workflow
        # authorization when no trigger is registered.
        return unless ::Ai::FlowTrigger.registered_for?(project.id, hook_scope)

        parent_workflow = nil
        if params['gitlab_composite_actor_id'].present?
          # Until chaining is bounded, flows must not start other flows through events.
          # See https://gitlab.com/gitlab-org/gitlab/-/work_items/630476
          unless Feature.enabled?(:ai_flow_trigger_chaining, project.root_ancestor)
            return log_flow_originated_skip(params, 'Event caused by a flow, skipping flow triggers.')
          end

          parent_workflow = ::Ai::FlowTriggers::CallerContext.authorized_parent_workflow(
            params['gitlab_duo_workflow_id'], user)

          unless parent_workflow
            return log_flow_originated_skip(params,
              'Event caused by a flow without an authorized parent workflow, skipping flow triggers.')
          end
        end

        ::Ai::FlowTriggers::EventTriggerService.new(
          project: project,
          current_user: user,
          event: hook_scope,
          data: data.deep_symbolize_keys,
          parent_workflow: parent_workflow
        ).execute
      end

      private

      def log_flow_originated_skip(params, message)
        logger.info(structured_payload(message: message,
          reason: :non_human_trigger_not_permitted,
          gitlab_composite_actor_id: params['gitlab_composite_actor_id'],
          Labkit::Fields::DUO_WORKFLOW_ID => params['gitlab_duo_workflow_id']))
      end
    end
  end
end
