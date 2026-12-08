# frozen_string_literal: true

module Ai
  module FlowTriggers
    class CreateService < BaseService
      def initialize(current_user:, project: nil, group: nil, authorization_context: nil)
        unless authorization_context.nil? ||
            authorization_context.is_a?(::Ai::Catalog::Flows::InheritedProjectAuthorization)
          raise ArgumentError, 'Invalid inherited foundational-flow authorization context'
        end

        @project = project
        @group = group
        @current_user = current_user
        @authorization_context = authorization_context
      end

      def execute(params)
        return disallow_new_external_agent_error unless allow_external_agent_trigger?(params)
        return group_autonomous_error if group && ::Ai::FlowTrigger.includes_autonomous?(params[:event_types])
        return group_consumer_required_error if group && params[:ai_catalog_item_consumer_id].blank?

        consumer = ai_catalog_item_consumer(params[:ai_catalog_item_consumer_id])

        config_error = custom_flow_config_error(consumer)
        return config_error if config_error

        goals_error = new_service_account_goals_error(params, consumer)
        return goals_error if goals_error

        result = super do |params|
          # Serializes concurrent creates, so the one-trigger-per-consumer validation sees the other insert.
          consumer.lock! if group && consumer&.group_id == group.id

          ::Ai::FlowTrigger.create(params.merge(project: project, group: group))
        end

        if result.success?
          audit_flow_trigger('flow_trigger_created', result.payload)
          # Schedule config arrives inside the trigger's filter JSON, but execution
          # is driven by Ai::FlowSchedule rows (the dispatcher only scans next_run_at),
          # so the rows must be materialized from the filter or the schedule never fires.
          sync_result = ::Ai::FlowSchedules::SyncFromTriggerService.new(trigger: result.payload).execute

          log_flow_schedule_sync_error(result.payload, sync_result.message) if sync_result.error?
        end

        result
      end

      def allow_external_agent_trigger?(params)
        return true if new_external_agents_allowed?

        params[:config_path].blank?
      end

      private

      attr_reader :group

      def group_consumer_required_error
        ServiceResponse.error(
          message: s_("AICatalog|A group trigger must use the group's inheritance configuration"),
          reason: ERROR_REASON_INVALID_TRIGGER
        )
      end

      def authorized?
        Ability.allowed?(current_user, :create_ai_flow_trigger, permission_subject)
      end

      # There is no trigger yet, so both use the container the trigger is created in.
      def permission_subject
        container
      end

      def container
        project || group
      end
    end
  end
end
