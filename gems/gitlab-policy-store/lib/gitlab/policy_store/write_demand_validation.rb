# frozen_string_literal: true

module Gitlab
  module PolicyStore
    # A policy with a set_setting action writes the values its rules declare. A demand that
    # is not a constant path and value would surface only while violated, so two such policies
    # could undo each other's writes unseen: https://gitlab.com/gitlab-org/gitlab/-/work_items/640418
    # Bound to set_setting alone: a new WRITE_ACTIONS member must opt in here on purpose.
    module WriteDemandValidation
      private

      # @param actions [Array<Hash>, nil] the policy's actions
      # @param violation_details [Array<Hash>] the merged program's details
      # @param detail_issues [Array<Hash>] each authored rule's unreadable details, with its `field`
      # @raise [Gitlab::PolicyStore::ValidationError] when the policy writes and a demand is not declared
      def validate_write_demands!(actions, violation_details, detail_issues)
        return unless writes?(actions)

        unless detail_issues.empty?
          raise PolicyStore::ValidationError,
            "#{reported_issues(detail_issues)}. #{declare_instruction}"
        end

        undeclared = violation_details.find { |detail| !detail.key?(:expected) }
        if undeclared
          raise PolicyStore::ValidationError,
            "rules name no expected value for #{undeclared[:path]}. #{declare_instruction}"
        end

        conflicting_path = conflicting_path(violation_details)
        return unless conflicting_path

        raise PolicyStore::ValidationError,
          "rules expect different values for #{conflicting_path}, so a write action cannot satisfy both"
      end

      def writes?(actions)
        Array(actions).any? { |action| action.is_a?(Hash) && action['type'] == Actions::SET_SETTING }
      end

      def declare_instruction
        "A policy with a #{Actions::SET_SETTING} action must give each violation " \
          "details path and expected value as constants"
      end

      def reported_issues(detail_issues)
        detail_issues.map do |issue|
          location = issue[:location].to_s.empty? ? '' : " (at #{issue[:location]})"

          "#{issue[:field]} is invalid: #{issue[:message]}#{location}"
        end.join('; ')
      end

      # Compared with ==, as the engine compares numbers, so 1 and 1.0 agree.
      def conflicting_path(violation_details)
        violation_details.group_by { |detail| detail[:path] }.each do |path, details|
          values = details.map { |detail| detail[:expected] }
          return path if values.any? { |value| value != values.first }
        end

        nil
      end
    end
  end
end
