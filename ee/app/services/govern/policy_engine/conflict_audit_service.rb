# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Writes one audit event for each policy in a conflict, scoped to where that
    # policy was authored, so every author sees what the other policies demand.
    # A compliant policy runs no actions, so this does not wait for log_audit_trail.
    class ConflictAuditService
      EVENT_NAME = 'govern_policy_conflict_detected'

      # @param conflicted [Hash{String => Hash{Integer => Object}}] each conflicted
      #   setting, with the value every writing policy demands for it
      def initialize(subject:, actor:, policies:, conflicted:)
        @subject = subject
        @actor = actor
        @policies = policies
        @conflicted = conflicted
      end

      def execute
        conflicts_by_policy.each { |policy, conflicts| audit(policy, conflicts) }
      end

      private

      attr_reader :subject, :actor, :policies, :conflicted

      def conflicts_by_policy
        conflicted.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |(setting, by_policy), result|
          by_policy.each do |policy_id, expected|
            others = by_policy.reject { |id, value| id == policy_id || value == expected }
              .map { |id, value| { policy: policies[id], expected: value } }

            result[policies[policy_id]] << { setting: setting, expected: expected, others: others }
          end
        end
      end

      def audit(policy, conflicts)
        ::Gitlab::Audit::Auditor.audit(
          name: EVENT_NAME,
          author: actor,
          scope: AuditScope.for(policy),
          target: subject,
          message: message(policy, conflicts),
          additional_details: additional_details(policy, conflicts)
        )
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
          e, govern_policy_id: policy.id, subject_id: subject.id
        )
      end

      def message(policy, conflicts)
        lines = conflicts.map do |conflict|
          demands = conflict[:others].map { |other| "'#{other[:policy].name}' demands #{dump(other[:expected])}" }

          "#{conflict[:setting]} (#{["this policy demands #{dump(conflict[:expected])}", *demands].join(', ')})"
        end

        "Settings enforcement policy '#{policy.name}' conflicts with other enforce policies, " \
          "so no value is written for: #{lines.join('; ')}"
      end

      def additional_details(policy, conflicts)
        {
          govern_policy_id: policy.id,
          policy_name: policy.name,
          policy_version: policy.version,
          trigger: policy.trigger_type,
          mode: policy.mode,
          settings: conflicts.map { |conflict| conflict[:setting] }, # rubocop:disable Rails/Pluck -- plain array of hashes
          conflicts: conflicts.map do |conflict|
            {
              setting: conflict[:setting],
              expected: dump(conflict[:expected]),
              conflicting_policies: conflict[:others].map do |other|
                { govern_policy_id: other[:policy].id, policy_name: other[:policy].name,
                  expected: dump(other[:expected]) }
              end
            }
          end
        }
      end

      def dump(value)
        # One JSON type per field, so streaming destinations can map it.
        ::Gitlab::Json.dump(value)
      end
    end
  end
end
