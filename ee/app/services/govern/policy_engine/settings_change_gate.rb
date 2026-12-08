# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Evaluates a settings write before it reaches the database. It reacts only
    # to settings whose value this write changes, so one drifted setting cannot
    # freeze the whole settings page. Noncompliance elsewhere is the drift check's job.
    class SettingsChangeGate
      WARNINGS_RESULT_KEY = :govern_warnings
      REFUSALS_RESULT_KEY = :govern_refusals

      Verdict = Struct.new(:refusals, :warnings, :undecided, keyword_init: true) do
        def refused?
          refusals.any?
        end

        def undecided?
          !!undecided
        end

        def refusal_message
          refusals.map { |refusal| refusal[:message] }.join(' ')
        end

        def warning_messages
          warnings.map { |warning| warning[:message] }
        end
      end

      Evaluation = Data.define(:context, :changed_keys)

      TRIGGER = ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_CHANGE_REQUESTED

      PASS = Verdict.new(refusals: [], warnings: [], undecided: false).freeze

      # Govern::PoliciesHelper renders this same sentence with the policy name
      # linked, so the template lives here once; plain-text consumers format it
      # with empty link tags.
      def self.locked_attribution_template(count)
        ns_(
          "PolicyStore|The setting %{settings} is locked by the policy '%{link_start}%{policy_name}%{link_end}'.",
          "PolicyStore|The settings %{settings} are locked by the policy '%{link_start}%{policy_name}%{link_end}'.",
          count
        )
      end

      def self.undecided_message
        s_('PolicyStore|Update rejected because security policies failed to evaluate.')
      end

      # Owned here for the same reason as locked_attribution_template above.
      def self.warning_attribution_template(count, would_block:)
        if would_block
          ns_(
            "PolicyStore|The change to the setting %{settings} would be blocked by the policy " \
              "'%{link_start}%{policy_name}%{link_end}' if the policy were in enforce mode.",
            "PolicyStore|The changes to the settings %{settings} would be blocked by the policy " \
              "'%{link_start}%{policy_name}%{link_end}' if the policy were in enforce mode.",
            count
          )
        else
          ns_(
            "PolicyStore|The policy '%{link_start}%{policy_name}%{link_end}' reports the change to " \
              "the setting %{settings} as a violation.",
            "PolicyStore|The policy '%{link_start}%{policy_name}%{link_end}' reports the changes to " \
              "the settings %{settings} as a violation.",
            count
          )
        end
      end

      # policy_set answers .for(project:, trigger:); a batch caller passes one
      # BatchPolicySet so the store is read once for all its projects.
      def self.for_project(project:, actor:, params:, policy_set: PolicySet)
        proposed = ProposedProjectSettings.from_params(params)

        new(subject: project, actor: actor, proposed: proposed, policy_set: policy_set,
          context_builder: -> {
            ProjectSettingsContext.build(project: project, trigger: TRIGGER, actor: actor)
          },
          settings_path: ProjectSettingsContext::SETTINGS_PATH)
      end

      def initialize(subject:, actor:, proposed:, context_builder:, settings_path:, policy_set: PolicySet)
        @subject = subject
        @actor = actor
        @proposed = proposed
        @context_builder = context_builder
        @settings_path = settings_path
        @policy_set = policy_set
      end

      def execute
        return PASS if proposed.empty?
        return PASS unless enabled?

        evaluation = prepare_evaluation
        return evaluation unless evaluation.is_a?(Evaluation)

        result = EvaluateService.new(
          subject: subject, actor: actor, trigger: TRIGGER, context: evaluation.context,
          policy_set: policy_set,
          dispatch_if: ->(decision, policy) { touched_settings(decision, policy, evaluation.changed_keys).any? }
        ).execute

        verdict_from(result, evaluation.changed_keys)
      end

      private

      attr_reader :subject, :actor, :proposed, :context_builder, :settings_path, :policy_set

      def enabled?
        subject.organization.policy_store_experiment_active? || subject.policy_store_experiment_active?
      end

      # A fault before the engine runs becomes an undecided verdict. Past that
      # point a decision may already be recorded or dispatched, so it raises.
      def prepare_evaluation
        context = context_builder.call
        settings = context.dig(*settings_path)
        changes = changed_settings(settings)
        return PASS if changes.empty?

        settings.merge!(changes)
        Evaluation.new(context: context, changed_keys: changes.keys)
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, subject_id: subject.id)

        undecided_verdict(e.message)
      end

      # A key the context leaves out is not enforceable here, so it stays out.
      def changed_settings(settings)
        proposed.slice(*settings.keys).reject { |key, value| settings[key] == value }
      end

      def undecided_verdict(error_message)
        log_undecided(error_message)

        Verdict.new(refusals: [], warnings: [], undecided: !fail_open?)
      end

      def log_undecided(error_message)
        log(event: 'govern_gate_undecided', error_message: error_message, fail_open: fail_open?)
      end

      def fail_open?
        Feature.enabled?(:policy_engine_fail_open_on_undecided_evaluation, subject, type: :ops)
      end

      def verdict_from(result, changed_keys)
        refusals = []
        warnings = []
        unknown_details = []

        result.decisions.each do |decision|
          next unless decision[:matched] && decision[:error].nil?

          policy = result.policies[decision[:policy_id]]
          next unless policy

          settings = attributed_settings(decision, policy)
          next log_unattributed(decision, policy) if settings == []

          unknown_details << policy.id if settings.nil?
          touched = settings.nil? ? changed_keys : settings & changed_keys
          next if touched.empty?

          classify(decision, policy, touched, refusals, warnings)
        end

        log_refusals(refusals, unknown_details) if refusals.any?

        # One undecided policy must not drop the refusals of the policies that decided.
        undecided = result.verdict == :undecidable
        log_undecided(result.error) if undecided

        Verdict.new(refusals: refusals, warnings: warnings, undecided: undecided && !fail_open?)
      end

      # A policy refusing for unknown violation details needs a re-save to derive them.
      def log_refusals(refusals, unknown_details)
        refused = refusals.map { |refusal| refusal[:policy].id }

        log(event: 'govern_gate_refused', policies: refused, unknown_violation_details: refused & unknown_details)
      end

      # Only an enforce-mode block could have refused, so only its loss is worth logging.
      def log_unattributed(decision, policy)
        return unless policy.mode_enforce? && block_action(decision)

        log(event: 'govern_gate_unattributed', policy_id: policy.id)
      end

      # An audit-mode policy only records, so it neither refuses nor warns.
      def classify(decision, policy, touched, refusals, warnings)
        # would_block predicts what the enforce branch would do, so both
        # branches must share one rule for what counts as blocking.
        blocks = decision[:actions].to_a.any? do |action|
          action[:action_type] == ::Gitlab::PolicyStore::Actions::BLOCK
        end

        authored = terminate(authored_block_message(decision))

        if policy.mode_enforce? && blocks
          refusals << { policy: policy, settings: touched, authored_message: authored,
                        message: refusal_message(authored, policy, touched) }
        elsif policy.mode_warn?
          warnings << { policy: policy, settings: touched, authored_message: authored, would_block: blocks,
                        message: warning_message(authored, policy, touched, blocks) }
        end
      end

      def touched_settings(decision, policy, changed_keys)
        settings = attributed_settings(decision, policy)

        settings.nil? ? changed_keys : settings & changed_keys
      end

      # Nil means the whole write. A reason that names no project setting falls back to every
      # setting the policy constrains, and to the whole write when those are unknown, so the gate
      # fails closed. Empty details are unknown too: the decision carries none for an underived policy.
      def attributed_settings(decision, policy)
        settings = ViolationDetails.fired_targets(decision).map do |target|
          SettingDrift.setting_for(target&.dig(:path))
        end
        return settings unless settings.empty? || settings.include?(nil)
        return if policy.violation_details.blank?

        settings.compact | constrained_settings(policy)
      end

      def constrained_settings(policy)
        policy.violation_details
          .filter_map { |detail| SettingDrift.setting_for(detail[ViolationDetails::PATH_KEY]) }
          .uniq
      end

      def refusal_message(authored, policy, touched)
        attributed_message(self.class.locked_attribution_template(touched.size), authored, policy, touched)
      end

      def warning_message(authored, policy, touched, would_block)
        attributed_message(
          self.class.warning_attribution_template(touched.size, would_block: would_block), authored, policy, touched)
      end

      def attributed_message(template, authored, policy, touched)
        attribution = format(template,
          settings: touched.to_sentence, policy_name: policy.name, link_start: '', link_end: '')

        [attribution, authored].compact.join(' ')
      end

      # Refusals and warnings each join into one message with spaces, so an authored
      # message that ends without punctuation would fuse into the next attribution.
      def terminate(message)
        return message if message.nil? || message.match?(/[[:punct:]]\z/)

        "#{message}."
      end

      def authored_block_message(decision)
        block_action(decision)&.dig(:message).presence
      end

      def block_action(decision)
        decision[:actions].to_a.find { |action| action[:action_type] == ::Gitlab::PolicyStore::Actions::BLOCK }
      end

      def log(payload)
        Gitlab::AppJsonLogger.info(
          feature_category: :security_policy_management,
          subject_kind: subject.class.name.downcase,
          subject_id: subject.id,
          **payload
        )
      end
    end
  end
end
