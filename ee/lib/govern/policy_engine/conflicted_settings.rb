# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Settings that two enforce policies demand different values for. Checked
    # per evaluation, because policies that did not overlap when saved can overlap later.
    #
    # Read from the declared demands and action types of each evaluated policy,
    # so a compliant policy still counts. https://gitlab.com/gitlab-org/gitlab/-/work_items/640418
    class ConflictedSettings
      # @param policies [Array<DecidedPolicy>] every decided policy of the evaluation
      # @return [Hash{String => Hash{Integer => Object}}] each conflicted
      #   setting, with the value every writing policy demands for it
      def self.for(policies:)
        new(policies).to_h
      end

      def initialize(policies)
        @policies = policies
      end

      def to_h
        demanded.select { |_setting, by_policy| disagree?(by_policy.values) }
      end

      private

      attr_reader :policies

      # @note compared with ==, as the engine compares numbers, so 1 and 1.0 agree
      def disagree?(values)
        values.any? { |value| value != values.first }
      end

      def demanded
        policies.each_with_object(Hash.new { |hash, key| hash[key] = {} }) do |policy, demands|
          next unless writing?(policy)

          SettingDrift.from_declared(policy.violation_details).each do |drift|
            demands[drift.setting][policy.id] = drift.expected
          end
        end
      end

      def writing?(policy)
        policy.mode_enforce? &&
          Array(policy.action_types).any? { |action_type| ActionCatalog.writes?(action_type) }
      end
    end
  end
end
