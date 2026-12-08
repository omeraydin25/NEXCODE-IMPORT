# frozen_string_literal: true

module Govern
  module PolicyEngine
    class DecisionProcessor
      include Gitlab::Utils::StrongMemoize

      def initialize(subject:, actor:, trigger:, policies:, dispatch_if: nil, record_evaluations: true)
        @subject = subject
        @actor = actor
        @trigger = trigger
        @dispatch_if = dispatch_if
        @record_evaluations = record_evaluations
        @sources = policies.index_by { |policy| policy[:id] }
      end

      def process(response)
        decisions = response[:decisions]
        policies = decided_policies(decisions)
        evaluated_at = Time.current
        conflicted = conflicted_settings(decisions, policies)

        decisions.each do |decision|
          policy = policies[decision[:policy_id]]
          next log(event: 'govern_unknown_policy', policy_id: decision[:policy_id]) unless policy

          act_on(decision, policy, conflicted, evaluated_at)
        end

        EvaluateService::Result.new(
          verdict: verdict(response), decisions: decisions, identifier: response[:identifier], policies: policies
        )
      end

      private

      attr_reader :subject, :actor, :trigger, :dispatch_if, :record_evaluations, :sources

      # Dispatch runs first and outside the transaction: it writes audit events
      # on main and enqueues their streaming, which a Sec transaction neither
      # covers nor should hold open.
      def act_on(decision, policy, conflicted, evaluated_at)
        dispatchable = dispatchable?(decision, policy)
        outcomes = dispatchable ? dispatch_actions(decision, policy, conflicted) : []

        persist(decision, policy, evaluated_at, outcomes, track: dispatchable && !gate_trigger?)
      end

      # A policy deleted after the engine answered fails validation, or the foreign key when it goes
      # between the two. It is skipped like an unknown one, but any other fault propagates.
      def persist(decision, policy, evaluated_at, outcomes, track:)
        ::SecApplicationRecord.transaction do
          record_evaluation(decision, policy, evaluated_at) if record_evaluations
          # Enforcement rows track stored state, which a proposed write is not.
          # A decision outside dispatch_if ran no actions, so its row keeps the last real outcome.
          track_enforcement(decision, policy, evaluated_at, outcomes) if track
        end
      rescue ActiveRecord::InvalidForeignKey, ::Gitlab::PolicyStore::ValidationError
        raise if policy_exists?(policy)

        log(event: 'govern_unknown_policy', policy_id: policy.id)
      end

      def policy_exists?(policy)
        ::Gitlab::PolicyStore.list(organization_id: organization_id, ids: [policy.id]).items.any?
      end

      def dispatchable?(decision, policy)
        dispatch_if.nil? || dispatch_if.call(decision, policy)
      end

      # A decision for a policy outside the evaluated set gets no entry, so nothing is acted on for it.
      def decided_policies(decisions)
        decisions.each_with_object({}) do |decision, policies|
          source = sources[decision[:policy_id]]
          next unless source

          policies[source[:id]] = DecidedPolicy.from_decision(decision, source: source, trigger_type: trigger)
        end
      end

      # An undecided policy is never allow, and any gating action denies.
      # GLAZ stamps gating from the policy's enforcement mode, so an audit or
      # warn match reports its actions non-gating and never denies here.
      def verdict(response)
        return :undecidable if response[:undecided_policy_ids].any?
        return :deny if response[:decisions].any? { |d| d[:actions].any? { |a| a[:gating] } }

        :allow
      end

      def record_evaluation(decision, policy, evaluated_at)
        # TODO: record an undecided policy as undecidable once the evaluation
        # verdict enum has that value. Deny is the fail-closed stand-in.
        # https://gitlab.com/gitlab-org/gitlab/-/work_items/634766
        violated = decision[:error] || decision[:matched]

        Gitlab::PolicyStore.record_evaluation(
          organization_id: organization_id,
          policy_id: policy.id,
          policy_version: policy.version,
          trigger_type: trigger,
          mode: policy.mode,
          verdict: violated ? 'deny' : 'allow',
          evaluated_at: evaluated_at,
          project_id: subject.id,
          user_id: actor.id,
          violations: violations_for(decision)
        )
      end

      def violations_for(decision)
        ViolationDetails.from_decision(decision).to_a.map { |detail| { 'details' => detail } }
      end

      # A gate evaluation writes nothing back, so it has no conflict to report.
      def conflicted_settings(decisions, policies)
        return {} if gate_trigger?

        conflicted = ConflictedSettings.for(policies: policies.values)

        if conflicted.any?
          log_conflicts(conflicted)
          auditable = auditable_conflicts(conflicted, decisions, policies)
          ConflictAuditService.new(subject: subject, actor: actor, policies: policies, conflicted: auditable).execute
        end

        conflicted
      end

      # Only conflicts that a dispatchable policy takes part in, so a save-time check for one policy
      # does not repeat the scheduled run's events for conflicts between other policies.
      def auditable_conflicts(conflicted, decisions, policies)
        return conflicted if dispatch_if.nil?

        dispatchable_ids = decisions.filter_map do |decision|
          policy = policies[decision[:policy_id]]
          policy.id if policy && dispatchable?(decision, policy)
        end

        conflicted.select { |_setting, by_policy| by_policy.keys.intersect?(dispatchable_ids) }
      end

      # Expected values carry the setting's own JSON type. Serialize them so
      # the log field keeps one type for Elasticsearch's field mapping.
      def log_conflicts(conflicted)
        conflicts = conflicted.flat_map do |setting, by_policy|
          by_policy.map do |policy_id, expected|
            { setting: setting, policy_id: policy_id, expected: Gitlab::Json.dump(expected) }
          end
        end

        log(event: 'govern_policy_conflict', conflicts: conflicts)
      end

      def dispatch_actions(decision, policy, conflicted)
        return [] unless decision[:matched] && decision[:error].nil?

        decision[:actions].filter_map do |action|
          action_type = action[:action_type]

          # A gate judges a proposed change that may never commit, so a write
          # must not fire from it. The store does not refuse the pairing yet.
          next if gate_trigger? && ActionCatalog.writes?(action_type)

          unless ActionCatalog.known?(action_type)
            log(event: 'govern_unhandled_action', action_type: action_type, policy_id: policy.id)
            next
          end

          executor = ActionCatalog.executor_for(action_type, enforce: policy.mode_enforce?)
          next unless executor

          dispatch(executor, action, decision, policy, conflicted)
        end
      end

      def dispatch(executor, action, decision, policy, conflicted)
        outcome = executor.constantize.new(
          subject: subject, policy: policy, decision: decision, action: action, actor: actor,
          params: { conflicted_settings: conflicted.keys }
        ).execute

        log(event: 'govern_action_dispatched', action_type: action[:action_type], policy_id: policy.id, **outcome)

        outcome
      end

      # Skips validations: the policy was loaded for this organization, and the
      # unique index stands in for the uniqueness validation.
      def track_enforcement(decision, policy, evaluated_at, outcomes)
        Govern::PolicyEnforcement.upsert(
          {
            organization_id: organization_id,
            govern_policy_id: policy.id,
            project_id: subject.id,
            state: EnforcementState.for(decision: decision, policy: policy, outcomes: outcomes),
            last_evaluated_at: evaluated_at
          },
          unique_by: :unique_govern_policy_enforcements_org_policy_and_project,
          update_only: %i[state last_evaluated_at]
        )
      end

      # A gate trigger evaluates a proposed change that may never commit.
      # GOVERN-016: filtering on triggers uses the kind, never the name.
      def gate_trigger?
        ::Gitlab::PolicyStore::Triggers.gate?(trigger)
      end
      strong_memoize_attr :gate_trigger?

      def organization_id
        subject.organization_id
      end

      def log(payload)
        Gitlab::AppJsonLogger.info(
          feature_category: :security_policy_management,
          subject_kind: :project,
          subject_id: subject.id,
          trigger: trigger,
          **payload
        )
      end
    end
  end
end
