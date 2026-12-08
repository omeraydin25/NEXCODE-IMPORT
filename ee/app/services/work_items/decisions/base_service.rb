# frozen_string_literal: true

module WorkItems
  module Decisions
    class BaseService
      def initialize(current_user:, work_item: nil, decision: nil, params: {})
        @current_user = current_user
        @decision = decision
        @work_item = decision ? decision.work_item : work_item
        @params = params
      end

      private

      attr_reader :decision, :work_item, :current_user, :params

      def allowed?
        # get_widget covers type registration, ai_workflows licensing, and the decision_log feature flag
        Ability.allowed?(current_user, required_ability, work_item) && work_item.get_widget(:decision_log).present?
      end

      def required_ability
        raise Gitlab::AbstractMethodError, "#{self.class} must implement #required_ability"
      end

      def moved_message
        s_('WorkItemDecisionLog|Decisions on a moved work item cannot be changed. Manage them on the new work item.')
      end

      def with_locked_decision
        ApplicationRecord.transaction do
          next ServiceResponse.error(message: _('Decision not found'), reason: :not_found) unless lock_decision

          # lock! reloads the decision and drops its cached work_item; reattach it to skip a re-query
          decision.association(:work_item).target = work_item

          yield
        end
      end

      def lock_decision
        decision.lock!
        true
      rescue ActiveRecord::RecordNotFound
        false
      end
    end
  end
end
