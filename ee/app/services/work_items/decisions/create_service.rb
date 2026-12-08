# frozen_string_literal: true

module WorkItems
  module Decisions
    class CreateService < BaseService
      include Gitlab::Utils::StrongMemoize
      include ::Gitlab::Loggable

      def initialize(current_user:, work_item:, params: {})
        super
      end

      def execute
        error = validate_params
        return ServiceResponse.error(message: error) if error

        decision = create_decision!
        track_event(decision) if params[:resolution]

        SystemNoteService.decision_recorded(decision, current_user) if params[:resolution]

        ServiceResponse.success(payload: { decision: decision })
      rescue ActiveRecord::RecordInvalid => e
        limit_reached if e.record.is_a?(WorkItems::Decision) && e.record.too_many_decisions?

        ServiceResponse.error(message: e.record.errors.full_messages.to_sentence)
      end

      private

      def required_ability
        :create_work_item_decision
      end

      def validate_params
        return _('Operation not allowed') unless allowed?
        return moved_message if work_item.moved?
        return _('Note cannot resolve this decision') unless valid_resolving_note?
        return unless params[:resolution]

        return _('Options are not supported when creating a resolved decision') if options_params.any?

        return if resolver.present? && Ability.allowed?(resolver, :read_work_item_decision, work_item)

        _('Resolver must have access to the decision log')
      end

      def resolving_note
        params[:resolving_note]
      end

      def valid_resolving_note?
        return true if resolving_note.nil?

        Ability.allowed?(current_user, :read_note, resolving_note) &&
          ::WorkItems::Decision.new(work_item: work_item).resolvable_by_note?(resolving_note)
      end

      def create_decision!
        ApplicationRecord.transaction do
          decision = work_item.decisions.create!(
            author: current_user,
            question: params[:question].presence,
            description: params[:description],
            discussion_id: params[:discussion_id],
            resolving_note: resolving_note,
            source_link: params[:source_link].presence,
            workflow: params[:workflow],
            **resolution_attributes
          )

          options_params.each do |option_params|
            decision.options.create!(option_params.to_h.slice(:content, :description, :recommended))
          end

          create_resolution_option!(decision) if params[:resolution]

          decision
        end
      end

      def track_event(decision)
        ::Gitlab::WorkItems::Instrumentation::TrackingService.track_decision_event(
          event: ::Gitlab::WorkItems::Instrumentation::EventActions::DECISION_CREATE,
          decision: decision,
          current_user: current_user
        )
      end

      def limit_reached
        properties = ::Gitlab::WorkItems::Instrumentation::TrackingService.plan_event_properties(work_item)
        properties[:workflow_id] = params[:workflow].id if params[:workflow]

        log_limit_reached(properties[:workflow_id])
        track_limit_reached(properties)
      end

      def log_limit_reached(workflow_id)
        ::Gitlab::AppLogger.info(build_structured_payload_labkit(
          Labkit::Fields::LOG_MESSAGE => 'Decision not created because the work item reached the decisions limit',
          Labkit::Fields::GL_USER_ID => current_user.id,
          work_item_id: work_item.id,
          Labkit::Fields::DUO_WORKFLOW_ID => workflow_id,
          limit: WorkItems::Decision::MAX_DECISIONS_PER_WORK_ITEM
        ).compact)
      end

      def track_limit_reached(properties)
        ::Gitlab::WorkItems::Instrumentation::TrackingService.new(
          work_item: work_item,
          current_user: current_user,
          event: ::Gitlab::WorkItems::Instrumentation::EventActions::DECISION_LIMIT_REACHED,
          extra_properties: properties.merge(value: WorkItems::Decision::MAX_DECISIONS_PER_WORK_ITEM)
        ).execute
      end

      def create_resolution_option!(decision)
        decision.options.create!(content: params.dig(:resolution, :decision), selected: true)
      end

      def options_params
        Array(params[:options])
      end

      # resolved_at == created_at marks a decision recorded as already
      # resolved, distinguishing it from one resolved after creation
      def resolution_attributes
        return {} unless params[:resolution]

        now = Time.current

        {
          created_at: now,
          resolved_at: now,
          resolved_by: resolver,
          resolution_rationale: params.dig(:resolution, :rationale)
        }
      end

      def resolver
        resolved_by_id = params.dig(:resolution, :resolved_by_id)

        resolved_by_id ? User.find_by_id(resolved_by_id) : current_user
      end
      strong_memoize_attr :resolver
    end
  end
end
