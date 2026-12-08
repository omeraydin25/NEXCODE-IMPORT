# frozen_string_literal: true

module Security
  module ScanProfiles
    # Runs the settings gate on a secret detection profile change, because a git push profile turns
    # secret push protection on as the project setting does. Refused or undecided projects are withheld.
    class SecretPushProtectionGate
      include Gitlab::Utils::StrongMemoize

      TRIGGER = ::Govern::PolicyEngine::SettingsChangeGate::TRIGGER

      def initialize(profile:, current_user:)
        @profile = profile
        @current_user = current_user
      end

      # @param projects [Array<Project>] the projects the change touches, all under the profile's root namespace
      # @param push_profile_attached [Boolean] whether the change leaves a git push profile attached
      # @param linked_only [Boolean] whether to gate only the projects the profile is attached to
      # @param keeps_other_profiles [Boolean] whether the project keeps its other secret detection profiles
      # @return [Hash{Integer => String}] project ID => the error that withholds the project
      def withheld(projects, push_profile_attached:, linked_only: false, keeps_other_profiles: false)
        return {} if projects.empty? || !gated?

        project_ids = projects.map(&:id)
        project_ids = linked_project_ids(project_ids) if linked_only
        preloaded = preload(project_ids)
        policy_set = ::Govern::PolicyEngine::BatchPolicySet.new(organization: organization, projects: preloaded)

        preloaded.each_with_object({}) do |project, withheld|
          next unless policy_set.applies_to?(project: project, trigger: TRIGGER)

          message = gate_project(project, policy_set, push_profile_attached, keeps_other_profiles)
          withheld[project.id] = withheld_message(project, message) if message
        end
      end

      # @return [Array<Integer>] projects the last #withheld passed only because another git push profile stays
      def kept_by_other_profile
        @kept_by_other_profile ||= []
      end

      def withheld_message(project, message)
        "Project '#{project.name}' (#{project.full_path}): #{message}"
      end

      private

      attr_reader :profile, :current_user

      def gated?
        profile.secret_detection? && experiment_active? && active_settings_policies_exist?
      end
      strong_memoize_attr :gated?

      def experiment_active?
        organization.policy_store_experiment_active? || !!profile.namespace.try(:policy_store_experiment_active?)
      end

      # @note One store read per call: without an active settings policy the gate cannot refuse anything.
      def active_settings_policies_exist?
        ::Gitlab::PolicyStore.list(
          organization_id: organization.id,
          trigger_type: TRIGGER,
          lifecycle_state: ::Gitlab::PolicyStore::Ports::PolicyRepository::DEFAULT_LIFECYCLE_STATE,
          per_page: 1
        ).items.any?
      end

      def organization
        profile.namespace.organization
      end

      def linked_project_ids(project_ids)
        Security::ScanProfileProject
          .by_project_id(project_ids)
          .for_scan_profiles(profile.id)
          .limit(project_ids.size)
          .pluck(:project_id) # rubocop:disable CodeReuse/ActiveRecord -- specific use case
      end

      # @note Adds the route (full_path) and organization settings (enabled?) the gate reads outside the context.
      # rubocop:disable CodeReuse/ActiveRecord -- preloads the gate's per-project context associations
      def preload(project_ids)
        Project.id_in(project_ids)
          .preload(*::Govern::PolicyEngine::ProjectSettingsContext::PRELOAD_ASSOCIATIONS,
            :route, { organization: :settings })
          .to_a
      end
      # rubocop:enable CodeReuse/ActiveRecord

      def gate_project(project, policy_set, push_profile_attached, keeps_other_profiles)
        enabled = !!project.security_setting&.secret_push_protection_enabled || push_profile_attached
        kept = !enabled && keeps_other_profiles && other_push_profile?(project)
        message = refusal_message(verdict(project, enabled || kept, policy_set))
        kept_by_other_profile << project.id if kept && !message
        message
      end

      def other_push_profile?(project)
        project.security_scan_profiles.any? do |other|
          other.id != profile.id && !other.deleted? && other.secret_detection? && other.git_push_trigger?
        end
      end

      # @note A raise from the gate counts as undecided, so one project cannot abort the batch.
      def verdict(project, enabled, policy_set)
        ::Govern::PolicyEngine::SettingsChangeGate
          .for_project(project: project, actor: current_user, policy_set: policy_set,
            params: { secret_push_protection_enabled: enabled })
          .execute
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, subject_id: project.id)

        ::Govern::PolicyEngine::SettingsChangeGate::Verdict.new(refusals: [], warnings: [], undecided: true)
      end

      def refusal_message(verdict)
        return verdict.refusal_message if verdict.refused?

        ::Govern::PolicyEngine::SettingsChangeGate.undecided_message if verdict.undecided?
      end
    end
  end
end
