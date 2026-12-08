# frozen_string_literal: true

module WorkItems
  module Callbacks
    class AgentPlan < Base
      ALLOWED_PARAMS = %i[content readiness_score readiness_score_feedback].freeze

      def before_create
        handle_agent_plan_change unless excluded_in_new_type?
      end

      def before_update
        if excluded_in_new_type?
          if work_item.agent_plan.present?
            work_item.agent_plan.destroy!
            @agent_plan_event = ::Gitlab::WorkItems::Instrumentation::EventActions::AGENT_PLAN_DESTROY
          end

          return
        end

        handle_agent_plan_change
      end

      def after_save_commit
        if @ai_planning_enabled
          ::Gitlab::WorkItems::Instrumentation::TrackingService.track_ai_planning_enable(
            work_item: work_item, current_user: current_user, label: 'plan_write'
          )
        end

        if @agent_plan_event
          track_event(@agent_plan_event)
          create_workplan_system_note
        end

        return if @updated_readiness_score.nil?

        track_event(
          ::Gitlab::WorkItems::Instrumentation::EventActions::AGENT_PLAN_SCORE_UPDATE,
          value: @updated_readiness_score
        )
      end

      private

      def track_event(event, **extra_properties)
        tracking_service = ::Gitlab::WorkItems::Instrumentation::TrackingService

        tracking_service.new(
          work_item: work_item,
          current_user: current_user,
          event: event,
          extra_properties: tracking_service.plan_event_properties(work_item).merge(extra_properties)
        ).execute
      end

      def create_workplan_system_note
        change = workplan_note_change
        ::SystemNoteService.change_workplan_note(work_item, current_user, change) if change
      end

      # Clearing the content is how the UI deletes a plan. A destroy only happens on a type change
      # to one without the widget, where the note would be hidden from everyone.
      def workplan_note_change
        event_actions = ::Gitlab::WorkItems::Instrumentation::EventActions
        content_present = params[:content].present?

        case @agent_plan_event
        when event_actions::AGENT_PLAN_CREATE
          :added if content_present
        when event_actions::AGENT_PLAN_UPDATE
          content_present ? :updated : :removed
        end
      end

      def handle_agent_plan_change
        return unless agent_plan_change_requested?
        return unless has_permission?(:update_work_item) && has_permission?(:read_work_item_agent_plan)

        validate_readiness_score_flag!
        validate_readiness_score_feedback_flag!

        agent_plan = work_item.agent_plan || work_item.build_agent_plan

        apply_content(agent_plan) if params.key?(:content)
        agent_plan.readiness_score = params[:readiness_score] if params.key?(:readiness_score)

        if params.key?(:readiness_score_feedback)
          agent_plan.readiness_score_feedback = params[:readiness_score_feedback]
        elsif params.key?(:readiness_score)
          # Feedback describes the score it accompanies, so a new score without feedback drops the old one.
          agent_plan.readiness_score_feedback = nil
        end

        @updated_readiness_score = agent_plan.readiness_score if readiness_score_updated?(agent_plan)

        if enable_ai_planning?(agent_plan)
          agent_plan.ai_planning_enabled = true
          @ai_planning_enabled = agent_plan.ai_planning_enabled_changed?
        end

        raise_error(agent_plan.errors.full_messages.join(', ')) unless agent_plan.valid?
      end

      def apply_content(agent_plan)
        # Use content presence rather than row persistence: a score-only call can
        # persist a row with blank content, so persisted? is no longer a reliable
        # proxy for "the plan did not exist yet".
        had_content = agent_plan.content.present?
        content_changed = agent_plan.content != params[:content]
        agent_plan.content = params[:content]
        discard_readiness_score(agent_plan) if content_changed

        @agent_plan_event = if content_changed && !had_content
                              ::Gitlab::WorkItems::Instrumentation::EventActions::AGENT_PLAN_CREATE
                            elsif content_changed
                              ::Gitlab::WorkItems::Instrumentation::EventActions::AGENT_PLAN_UPDATE
                            end
      end

      # A score describes the content it was computed from. Score params in the same call are
      # applied after this and win.
      def discard_readiness_score(agent_plan)
        agent_plan.readiness_score = nil
        agent_plan.readiness_score_feedback = nil
      end

      # New content discards the old score, so a score sent with it is a new score even when the value matches.
      def readiness_score_updated?(agent_plan)
        params.key?(:readiness_score) && (agent_plan.readiness_score_changed? || @agent_plan_event.present?)
      end

      def agent_plan_change_requested?
        params.key?(:content) || params.key?(:readiness_score) || params.key?(:readiness_score_feedback)
      end

      def validate_readiness_score_flag!
        return unless params.key?(:readiness_score)
        return if workplan_enabled?

        raise_error(
          s_('WorkItems|The readiness_score field requires the workplan feature flag to be enabled.')
        )
      end

      def validate_readiness_score_feedback_flag!
        return unless params.key?(:readiness_score_feedback)
        return if workplan_enabled?

        raise_error(
          s_('WorkItems|The readiness_score_feedback field requires the workplan feature flag to be enabled.')
        )
      end

      # Gated by the same flag as the read path; a score set while disabled could not be read back.
      def workplan_enabled?
        Feature.enabled?(:workplan, work_item.namespace.root_ancestor)
      end

      # The widget is hidden while this flag is false, so anything worth rendering - plan content
      # or a readiness score - has to turn it on, whatever wrote it. Clearing the content does not
      # turn it off: the flag is a one-way opt-in.
      def enable_ai_planning?(agent_plan)
        agent_plan.content.present? || agent_plan.readiness_score.present?
      end
    end
  end
end
