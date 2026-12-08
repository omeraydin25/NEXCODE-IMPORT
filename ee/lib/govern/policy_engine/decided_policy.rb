# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The policy facts a decision is acted on with. Every fact the decision
    # carries counts; the policy as it was handed to the engine fills the rest,
    # so a released gem that forwards fewer facts still gets a full policy.
    # The trigger type is the one the evaluation ran for.
    #
    # TODO: stop reading the handed policy once GLAZ fetches the policies
    # and every decision names version, owner and action types.
    # https://gitlab.com/gitlab-org/gitlab/-/work_items/644566
    class DecidedPolicy < Data.define(
      :id, :organization_id, :name, :mode, :version, :namespace_id, :trigger_type, :action_types,
      :violation_details
    )
      FACTS = %i[name mode version namespace_id violation_details action_types].freeze
      # The decision names the configured action types, matched or not, under another key than the member.
      DECISION_KEYS = { action_types: :configured_action_types }.freeze
      # A nil namespace_id means organization-wide. A nil for any other fact is ignored.
      NULLABLE_FACTS = %i[namespace_id].freeze

      def self.from_decision(decision, source:, trigger_type:)
        values = FACTS.index_with do |fact|
          forwarded?(decision, fact) ? decision[decision_key(fact)] : source_fact(source, fact)
        end
        values[:violation_details] = string_keyed(values[:violation_details])

        new(id: source[:id], organization_id: source[:organization_id], trigger_type: trigger_type, **values)
      end

      def initialize(violation_details: nil, action_types: [], **facts)
        super
      end

      def mode_audit?
        mode == 'audit'
      end

      def mode_warn?
        mode == 'warn'
      end

      def mode_enforce?
        mode == 'enforce'
      end

      def self.decision_key(fact)
        DECISION_KEYS.fetch(fact, fact)
      end
      private_class_method :decision_key

      def self.forwarded?(decision, fact)
        key = decision_key(fact)

        decision.key?(key) && (!decision[key].nil? || NULLABLE_FACTS.include?(fact))
      end
      private_class_method :forwarded?

      def self.source_fact(source, fact)
        return source[fact] unless fact == :action_types

        Array(source[:actions]).map { |action| action['type'] } # rubocop:disable Rails/Pluck -- plain array of hashes, not a relation
      end
      private_class_method :source_fact

      # @note The gate reads each detail with string keys. A nil stays nil: the details are not derived yet.
      def self.string_keyed(details)
        details&.map(&:stringify_keys)
      end
      private_class_method :string_keyed
    end
  end
end
