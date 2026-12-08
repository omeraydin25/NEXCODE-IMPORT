# frozen_string_literal: true

module Emails
  module Ai
    module FlowSchedules
      def ai_flow_schedule_deactivated_email(schedule, recipient)
        raise ArgumentError, "recipient must be a single User, got #{recipient.class}" if recipient.is_a?(Array)

        @schedule = schedule
        @project = schedule.project
        @recipient = recipient
        automations = Feature.enabled?(:duo_automations, recipient)
        triggers_menu_title = automations ? s_('DuoAgentsPlatform|Automations') : s_('DuoAgentsPlatform|Triggers')
        @triggers_menu_path = "#{s_('DuoAgentsPlatform|AI')} > #{triggers_menu_title}"

        email_with_layout(
          to: recipient.notification_email_for(@project.group),
          subject: subject(
            format(s_('AiFlowSchedules|Flow schedule deactivated: %{description}'),
              description: schedule.description)
          )
        )
      end

      def ai_flow_schedule_quota_exhausted_email(project, recipient)
        raise ArgumentError, "recipient must be a single User, got #{recipient.class}" if recipient.is_a?(Array)

        @project = project
        @recipient = recipient
        automations = Feature.enabled?(:duo_automations, recipient)
        triggers_menu_title = automations ? s_('DuoAgentsPlatform|Automations') : s_('DuoAgentsPlatform|Triggers')
        @triggers_menu_path = "#{s_('DuoAgentsPlatform|AI')} > #{triggers_menu_title}"

        email_with_layout(
          to: recipient.notification_email_for(@project.group),
          subject: subject(
            format(s_('AiFlowSchedules|Scheduled automations are not running in %{project}'),
              project: project.full_name)
          )
        )
      end

      # @note No-op kept for one release so failure emails enqueued with
      #   `deliver_later` before the deploy are dropped instead of failing with
      #   NoMethodError.
      # @todo Remove in https://gitlab.com/gitlab-org/gitlab/-/work_items/642958
      def ai_flow_schedule_failure_email(_schedule, _recipient); end
    end
  end
end
