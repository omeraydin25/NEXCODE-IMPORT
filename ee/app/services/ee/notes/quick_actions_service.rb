# frozen_string_literal: true

module EE
  module Notes
    module QuickActionsService
      extend ActiveSupport::Concern
      extend ::Gitlab::Utils::Override
      include ::Gitlab::Utils::StrongMemoize
      include ::Gitlab::Loggable

      prepended do
        EE_SUPPORTED_NOTEABLES = %w[Epic].freeze
        EE::Notes::QuickActionsService.private_constant :EE_SUPPORTED_NOTEABLES
      end

      class_methods do
        extend ::Gitlab::Utils::Override

        override :supported_noteables
        def supported_noteables
          super + EE_SUPPORTED_NOTEABLES
        end
      end

      def noteable_update_service(note, update_params)
        return super unless note.for_epic?

        ::WorkItems::LegacyEpics::UpdateService.new(
          group: note.resource_parent, current_user: current_user, params: update_params
        )
      end

      # @note The decision is recorded here, not as a trigger, so a failure reaches the quick actions status.
      override :apply_updates
      def apply_updates(update_params, note)
        decision = update_params.delete(:decision)
        service_response = super
        return service_response unless decision && supported?(note)

        decision_response = record_decision(note, decision)
        return service_response || ServiceResponse.success if decision_response.success?

        ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
          Labkit::Fields::LOG_MESSAGE => 'Failed to record a decision from the /decision quick action',
          work_item_id: note.noteable_id,
          Labkit::Fields::ERROR_MESSAGE => decision_response.message
        ))

        errors = service_response&.error? ? Array.wrap(service_response.message) : []
        ServiceResponse.error(message: errors + [s_('WorkItemDecisionLog|The decision could not be recorded.')])
      end

      override :execute_triggers
      def execute_triggers(note, params)
        super

        execute_amazon_q_trigger(note, params)
      end

      def record_decision(note, decision)
        source_note = decision_source_note(note)

        ::WorkItems::Decisions::CreateService.new(
          work_item: note.noteable,
          current_user: current_user,
          params: {
            discussion_id: source_note&.discussion_id,
            resolving_note: source_note,
            resolution: { decision: decision }
          }
        ).execute
      end

      # @note A command-only note is never saved, so a reply links to the first note of its thread.
      #   A command-only top-level comment has no saved note to link to.
      def decision_source_note(note)
        return note if note.persisted?
        return if note.start_of_discussion?

        note.discussion.first_note
      end

      def execute_amazon_q_trigger(note, params)
        return unless params[:amazon_q]

        q_params = params.delete(:amazon_q)

        ::Ai::AmazonQ::AmazonQTriggerService.new(
          user: current_user,
          command: q_params[:command],
          input: q_params[:input],
          source: q_params[:source],
          note: note,
          discussion_id: q_params[:discussion_id]
        ).execute
      end
    end
  end
end
