# frozen_string_literal: true

module Govern
  module PolicyEngine
    class ToolCallGate
      TRIGGER = ::Gitlab::PolicyStore::Triggers::AI_AGENT_TOOL_CALL_REQUESTED

      ALLOW = 'allow'
      ASK = 'ask'
      DENY = 'deny'

      DECIDING_ACTIONS = [::Gitlab::PolicyStore::Actions::BLOCK, ::Gitlab::PolicyStore::Actions::ASK_USER].freeze

      # A policy that made the call ask or deny, with the decision it alone gives.
      Match = Data.define(:policy, :action_type, :decision)

      Verdict = Data.define(:decision, :message, :matches) do
        def initialize(decision:, message:, matches: [])
          super
        end
      end

      PASS = Verdict.new(decision: ALLOW, message: nil).freeze

      MAX_COMMAND_LENGTH = 65_536

      def self.enabled_for?(project)
        project.organization.policy_store_experiment_active? || project.policy_store_experiment_active?
      end

      def initialize(project:, actor:, tool_call:, can_ask_user: true)
        @project = project
        @actor = actor
        @tool_call = tool_call
        @can_ask_user = can_ask_user
      end

      def execute
        return PASS unless enabled?
        # Truncating would let padding hide a match from a policy, so an over-long command is denied.
        return too_long_verdict if command_too_long?

        context = build_context
        return undecided_verdict unless context

        result = EvaluateService.new(
          subject: project, actor: actor, trigger: TRIGGER, context: context, record_evaluations: false
        ).execute

        # One undecided policy must not drop the denials of the policies that decided.
        verdict = verdict_from(result)
        return undecided_verdict if result.verdict == :undecidable && verdict.decision != DENY && !fail_open?

        verdict
      end

      private

      attr_reader :project, :actor, :tool_call, :can_ask_user

      def enabled?
        self.class.enabled_for?(project)
      end

      def build_context
        ToolCallContext.build(project: project, trigger: TRIGGER, actor: actor, tool_call: tool_call)
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, project_id: project.id)

        nil
      end

      def command_too_long?
        tool_call.dig('command', 'raw').to_s.length > MAX_COMMAND_LENGTH
      end

      def too_long_verdict
        return PASS if fail_open?

        Verdict.new(
          decision: DENY,
          message: s_('GovernPolicies|The command is too long for GitLab to check against tool call policies')
        )
      end

      def undecided_verdict
        return PASS if fail_open?

        Verdict.new(decision: DENY, message: s_('GovernPolicies|GitLab could not evaluate the tool call policies'))
      end

      def fail_open?
        Feature.enabled?(:policy_engine_fail_open_on_undecided_evaluation, project, type: :ops)
      end

      def verdict_from(result)
        matched = matched_decisions(result)
        decision, deciding = decided_by(matched)
        matches = matches_from(matched)
        # ADR-001: where no approval prompt runs, an ask is allowed for now, and still recorded.
        return Verdict.new(decision: ALLOW, message: nil, matches: matches) if decision == ASK && !can_ask_user

        Verdict.new(decision: decision, message: message_for(decision, deciding), matches: matches)
      end

      def decided_by(matched)
        denying = enforcing(matched, ::Gitlab::PolicyStore::Actions::BLOCK)
        return [DENY, denying] if denying.any?

        asking = enforcing(matched, ::Gitlab::PolicyStore::Actions::ASK_USER)
        return [ASK, asking] if asking.any?

        [ALLOW, []]
      end

      def matched_decisions(result)
        result.decisions.filter_map do |decision|
          next unless decision[:matched] && decision[:error].nil?

          policy = result.policies[decision[:policy_id]]
          [decision, policy] if policy
        end
      end

      def matches_from(matched)
        matched.filter_map do |decision, policy|
          next unless policy.mode_enforce?

          action_type = DECIDING_ACTIONS.find do |type|
            decision[:actions].to_a.any? { |action| action[:action_type] == type }
          end
          next unless action_type

          Match.new(policy: policy, action_type: action_type, decision: match_decision(action_type))
        end
      end

      def match_decision(action_type)
        action_type == ::Gitlab::PolicyStore::Actions::ASK_USER ? ASK : DENY
      end

      def enforcing(matched, action_type)
        matched.select do |decision, policy|
          policy.mode_enforce? && decision[:actions].to_a.any? { |action| action[:action_type] == action_type }
        end
      end

      def message_for(decision_type, decisions_with_policies)
        decisions_with_policies.map do |decision, policy|
          authored_message(decision_type, decision).presence || fallback_message(decision_type, policy)
        end.join('; ').presence
      end

      def authored_message(decision_type, decision)
        action_type = deciding_action_type(decision_type)
        decision[:actions].to_a.find { |action| action[:action_type] == action_type }[:message]
      end

      def deciding_action_type(decision_type)
        decision_type == ASK ? ::Gitlab::PolicyStore::Actions::ASK_USER : ::Gitlab::PolicyStore::Actions::BLOCK
      end

      def fallback_message(decision_type, policy)
        if decision_type == ASK
          return format(s_("GovernPolicies|Policy '%{policy_name}' asks you to confirm this tool call"),
            policy_name: policy.name)
        end

        format(s_("GovernPolicies|Blocked by policy '%{policy_name}'"), policy_name: policy.name)
      end
    end
  end
end
