# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Shows what the settings policies demand of each setting of a project,
    # without enforcing or recording anything. It dry-runs each settings
    # trigger once and groups the decisions by the setting path they name.
    #
    # The preview is display only, so any fault gives an empty result and is
    # logged. SettingsChangeGate alone decides the save.
    class PreviewService < ::BaseProjectService
      SETTINGS_TRIGGERS = [
        ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_CHANGE_REQUESTED,
        ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_DRIFT_CHECKED
      ].freeze

      # Strongest first. A decided policy states a requirement, so an
      # undecided one is shown only when nothing else governs the path.
      STATE_RANK = %i[locked monitored warn undecided].freeze

      # An audit policy only records, so it governs nothing on the page.
      PREVIEWED_MODES = %w[enforce warn].freeze

      UNAVAILABLE = 'preview unavailable'

      Preview = Data.define(:path, :state, :expected, :actual, :violated, :policies, :messages, :overlapped)

      # The gate may refuse writes no row shows: for an incomplete policy (can lock, no derived
      # details), and for every changing save while any gate policy, in any mode, is undecided.
      Result = Data.define(:previews, :error, :incomplete_policy_ids, :undecided_policy_ids) do
        def initialize(previews: {}, error: nil, incomplete_policy_ids: [], undecided_policy_ids: [])
          super
        end
      end

      def execute
        return Result.new unless enabled?

        responses = previewed_triggers.to_h do |trigger|
          context = ProjectSettingsContext.build(project: project, trigger: trigger, actor: current_user)
          policies = PolicySet.for(project: project, trigger: trigger)
          [trigger, [dry_run(trigger, context, policies), context, policies.index_by { |policy| policy[:id] }]]
        end

        refs = Hash.new { |hash, path| hash[path] = [] }
        actuals = {}
        incomplete = []
        gate_undecided = []

        responses.each do |trigger, (response, context, policies)|
          gate_undecided |= undecided_ids(response) if ::Gitlab::PolicyStore::Triggers.gate?(trigger)
          collect(response, trigger, context, policies, refs: refs, actuals: actuals, incomplete: incomplete)
        end

        log(event: 'govern_preview_incomplete', policy_ids: incomplete) if incomplete.any?

        Result.new(
          previews: refs.to_h { |path, refs_on_path| [path, preview_for(path, refs_on_path, actuals[path])] },
          incomplete_policy_ids: incomplete,
          undecided_policy_ids: gate_undecided
        )
      rescue StandardError => e
        log_error(e)

        Result.new(error: UNAVAILABLE)
      end

      # @note Same switch as SettingsChangeGate, so the page previews what the save enforces.
      def enabled?
        project.organization.policy_store_experiment_active? || project.policy_store_experiment_active?
      end

      private

      # @note The store lookup accepts only authorable triggers, and no policy can
      #   target any other, so a settings trigger outside the catalogue is skipped.
      def previewed_triggers
        SETTINGS_TRIGGERS.select do |trigger|
          ::Gitlab::PolicyStore::Triggers::ALL.any? { |authorable| authorable[:id] == trigger }
        end
      end

      # @note The same policies the save gate hands to the engine, so the engine never calls the store.
      def dry_run(trigger, context, policies)
        response = Gitlab::Glaz.govern_policy_engine.evaluate_dry_run(
          trigger: trigger,
          context: context,
          principal: "users/#{current_user.id}",
          resource: "organizations/#{project.organization_id}/projects/#{project.id}",
          policies: policies
        )
        return response if response.is_a?(Hash) && response[:decisions].is_a?(Array)

        raise ArgumentError, 'dry run returned no decisions'
      end

      def undecided_ids(response)
        response[:undecided_policy_ids].to_a |
          response[:decisions].filter_map { |decision| decision[:policy_id] if decision[:error].present? }
      end

      # @note Read as SettingsChangeGate reads a decision: mode and actions from the policy, since a
      #   decision carries actions only when it matched.
      def collect(response, trigger, context, policies, refs:, actuals:, incomplete:)
        undecided_ids = undecided_ids(response)
        settings = context.dig(*ProjectSettingsContext::SETTINGS_PATH) || {}

        response[:decisions].each do |decision|
          policy = policies.fetch(decision[:policy_id])
          next unless PREVIEWED_MODES.include?(policy[:mode])

          details = DecidedPolicy.from_decision(decision, source: policy, trigger_type: trigger).violation_details
          incomplete << policy[:id] if lock_capable?(policy, trigger) && details.blank?

          undecided = undecided_ids.include?(policy[:id])
          state = undecided ? :undecided : state_for(policy, trigger)
          fired = fired_settings(decision)

          targets_for(decision, policy, details).each do |target|
            setting = SettingDrift.setting_for(target[:path])
            next unless setting && settings.key?(setting)

            actuals[target[:path]] = settings[setting]
            refs[target[:path]] << policy_ref(decision, policy, target, lockable(state, setting), fired)
          end
        end
      end

      # @note A gate trigger locks a setting only through an enforce policy with a block
      #   action, as SettingsChangeGate refuses.
      def state_for(policy, trigger)
        return :warn if policy[:mode] == 'warn'

        lock_capable?(policy, trigger) ? :locked : :monitored
      end

      def lock_capable?(policy, trigger)
        policy[:mode] == 'enforce' && ::Gitlab::PolicyStore::Triggers.gate?(trigger) &&
          policy[:actions].to_a.any? { |action| action['type'] == ::Gitlab::PolicyStore::Actions::BLOCK }
      end

      # @note A setting no save can propose never reaches the gate, so nothing locks it.
      def lockable(state, setting)
        return state unless state == :locked

        ProposedProjectSettings::KEYS.include?(setting) ? :locked : :monitored
      end

      # @return [Array<String, nil>] the setting each fired reason names, nil for a reason that names none
      def fired_settings(decision)
        ViolationDetails.fired_targets(decision).map { |target| SettingDrift.setting_for(target&.dig(:path)) }
      end

      # @note The gate holds the whole write for empty details, so the stored paths stand in for them.
      def targets_for(decision, policy, details)
        constrained = details.presence&.map(&:symbolize_keys) || policy[:violation_details].to_a

        (constrained + ViolationDetails.fired_targets(decision).compact).uniq { |target| target[:path] }
      end

      def policy_ref(decision, policy, target, state, fired)
        setting = SettingDrift.setting_for(target[:path])
        # Only the engine's verdict counts. A pathless reason violates every path, as the gate reads it.
        violated = fired.any? { |fired_setting| fired_setting.nil? || fired_setting == setting }

        {
          id: policy[:id], name: decision[:name], mode: policy[:mode], state: state, expected: target[:expected],
          violated: violated, message: (block_message(decision) if violated), web_path: web_path_for(policy)
        }
      end

      # @note Only the authored block message, as the gate shows it. The consumer words anything else.
      def block_message(decision)
        decision[:actions].to_a
          .find { |action| action[:action_type] == ::Gitlab::PolicyStore::Actions::BLOCK }&.dig(:message).presence
      end

      # @note As Govern::PoliciesHelper links it: to the owning group's policy page, or the
      #   organization's for an organization-wide policy, and only for a viewer who can read it there.
      def web_path_for(policy)
        scope = policy[:namespace_id] ? ancestor_groups[policy[:namespace_id]] : project.organization
        return unless scope && can_read_policies?(scope)

        helpers = Gitlab::Routing.url_helpers
        if scope.is_a?(::Group)
          helpers.group_security_policy_store_path(scope, policy[:id])
        else
          helpers.security_policy_store_policy_organization_path(scope, policy[:id])
        end
      end

      # @note PolicySet serves group policies only from the project's ancestor chain.
      def ancestor_groups
        project.ancestors.index_by(&:id)
      end
      strong_memoize_attr :ancestor_groups

      def can_read_policies?(scope)
        strong_memoize_with(:can_read_policies, scope) { Ability.allowed?(current_user, :read_govern_policy, scope) }
      end

      # @note A policy that names no compliant value neither sets expected nor overlaps. An
      #   undecided policy is listed only on a row no decided policy governs.
      def preview_for(path, refs, actual)
        state = refs.min_by { |ref| STATE_RANK.index(ref[:state]) }[:state]
        listed = state == :undecided ? refs : refs.reject { |ref| ref[:state] == :undecided }
        shown = refs.select { |ref| ref[:state] == state }
        expected = shown.map { |ref| ref[:expected] }.reject(&:nil?) # rubocop:disable Rails/Pluck -- plain hashes

        Preview.new(
          path: path, state: state, expected: expected.first, actual: actual,
          violated: shown.any? { |ref| ref[:violated] },
          policies: listed, messages: shown.filter_map { |ref| ref[:message] }.uniq,
          overlapped: expected.uniq.size > 1
        )
      end

      # @note An empty preview hides the fault from the page, so it has to reach error tracking.
      def log_error(error)
        Gitlab::ErrorTracking.track_exception(error, subject_kind: :project, subject_id: project.id)

        log(event: 'govern_preview_error', error_message: error.message)
      end

      def log(payload)
        Gitlab::AppJsonLogger.info(
          feature_category: :security_policy_management, subject_kind: :project, subject_id: project.id, **payload
        )
      end
    end
  end
end
