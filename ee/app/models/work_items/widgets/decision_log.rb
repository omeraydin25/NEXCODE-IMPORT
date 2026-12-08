# frozen_string_literal: true

module WorkItems
  module Widgets
    class DecisionLog < Base
      delegate :project, :namespace, to: :work_item

      def self.required_user_ability
        :read_work_item_decision
      end

      def self.quick_action_commands
        [:decision]
      end

      # Preloaded here rather than in a resolver so every GraphQL path
      # (list and single-item) loads options and description versions in one query
      def decisions
        work_item.decisions.preload(:options, :description_version)
      end
    end
  end
end
