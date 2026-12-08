# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Evaluates one trigger and project pair against the active policies.
    #
    # The engine runs in this process, so the policies are read from the
    # local store and handed to the engine with the request (PolicySet).
    #
    # A fault before the engine answers fails closed, so the result is
    # undecidable and nothing is dispatched. The save-point caller decides
    # what to do then. A fault after the engine returns propagates, because a
    # decision may already be recorded or dispatched by then.
    class EvaluateService
      # error_kind is :engine_runtime_error or :engine_argument_error after the
      # exception the engine raised, :policy_store_error when the store failed, and
      # :invalid_input when the project context or the policy set cannot be built.
      #
      # policies maps each decision's policy_id to its DecidedPolicy, so the
      # save-point caller can attribute a refusal without a second query.
      Result = Data.define(:verdict, :decisions, :identifier, :error, :error_kind, :policies) do
        def initialize(verdict:, decisions: [], identifier: nil, error: nil, error_kind: nil, policies: {})
          super
        end
      end

      # dispatch_if, a predicate on a decision and its policy, bounds action dispatch and the
      # enforcement state it produces. The engine evaluates every active policy
      # of the trigger on each call, and the evaluation record covers all of
      # them. nil dispatches for all of them too.
      #
      # policy_set answers .for(project:, trigger:) with the policies to evaluate.
      def initialize(
        subject:, actor:, trigger:, context: nil, dispatch_if: nil, policy_set: PolicySet, record_evaluations: true)
        raise ArgumentError, "subject must be a Project" unless subject.is_a?(Project)

        unless ::Gitlab::PolicyStore::Triggers::TYPES.include?(trigger)
          raise ArgumentError, "unknown trigger #{trigger.inspect}"
        end

        @subject = subject
        @actor = actor
        @trigger = trigger
        @context = context
        @dispatch_if = dispatch_if
        @policy_set = policy_set
        @record_evaluations = record_evaluations
      end

      def execute
        response, policies = evaluate
        return response if response.is_a?(Result)

        processor(policies).process(response)
      end

      private

      attr_reader :subject, :actor, :trigger

      # Returns the engine's response, or the fail-closed Result on a fault, with the
      # policies it was given.
      # The context and the policy set are built here, outside engine_evaluate,
      # so a fault in building either is not taken for an engine one.
      def evaluate
        policies = @policy_set.for(project: subject, trigger: trigger)
        [engine_evaluate(context, policies), policies]
      rescue Gitlab::PolicyStore::Error => e
        [undecidable(e, error_kind: :policy_store_error), []]
      rescue ArgumentError, RuntimeError, PolicySet::TooManyPolicies, PolicySet::InvalidPolicy => e
        [undecidable(e, error_kind: :invalid_input), []]
      end

      def engine_evaluate(context, policies)
        engine.evaluate(
          trigger: trigger,
          context: context,
          principal: "users/#{actor.id}",
          resource: "organizations/#{subject.organization_id}/projects/#{subject.id}",
          policies: policies
        )
      rescue ArgumentError => e
        undecidable(e, error_kind: :engine_argument_error)
      rescue RuntimeError => e
        undecidable(e, error_kind: :engine_runtime_error)
      end

      def undecidable(error, error_kind:)
        # Failing closed hides the fault from the caller, so an engine fault, a store
        # fault or a broken policy has to reach error tracking to be noticed at all.
        Gitlab::ErrorTracking.track_exception(error, subject_kind: :project, subject_id: subject.id, trigger: trigger)

        Result.new(verdict: :undecidable, error: error.message, error_kind: error_kind)
      end

      def processor(policies)
        DecisionProcessor.new(
          subject: subject, actor: actor, trigger: trigger, dispatch_if: @dispatch_if, policies: policies,
          record_evaluations: @record_evaluations
        )
      end

      def engine
        Gitlab::Glaz.govern_policy_engine
      end

      def context
        @context ||= ProjectSettingsContext.build(project: subject, trigger: trigger, actor: actor)
      end
    end
  end
end
