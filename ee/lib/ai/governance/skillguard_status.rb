# frozen_string_literal: true

module Ai
  module Governance
    # Whether SkillGuard can run, is set up, is switched on and has scanned for the AI Governance
    # dashboard's container (a top-level group or one of its projects), so the SkillGuard
    # card can tell "no findings" apart from "nothing is scanning" (#637873).
    class SkillguardStatus
      include Gitlab::Utils::StrongMemoize

      # The SkillGuard page of the group's Security configuration (a Vue route).
      SCANNER_PAGE_ANCHOR = '/scanners/SKILLGUARD'

      def initialize(container, user)
        @container = container
        @user = user
      end

      def to_h
        {
          licensed: licensed?,
          available: available?,
          configured: configured?,
          can_configure: can_configure?,
          configure_path: configure_path,
          enabled: enabled?,
          disabled_by_project: disabled_by_project?,
          project_fixable: project_fixable?,
          scanned: scanned?,
          scan_failed: scan_failed?,
          can_enable: can_enable?,
          settings_path: settings_path,
          can_enable_project: can_enable_project?,
          project_settings_path: project_settings_path
        }
      end

      # @note The top-level group has the plan SkillGuard needs (Ultimate with AI features). False means the card
      #   explains the plan; true with `available?` false means the flow is not offered here yet (its flag is off or the
      #   deployment does not offer it), which is not the group's to fix.
      def licensed?
        root_ancestor.licensed_feature_available?(:ai_features)
      end
      strong_memoize_attr :licensed?

      # @note Offered to the top-level group: licensed, offered on this deployment, and switched on by the flow's
      #   feature flag and by skillguard_analyzer, which gates the SkillGuard scan profiles. Asked through
      #   Security::AgenticAnalyzer, so the card is offered only where SkillGuard scans are ingested and reported.
      def available?
        return false unless flow&.available_for?(root_ancestor)

        ::Security::AgenticAnalyzer.flow_enabled?(
          container, ::Ai::Catalog::FoundationalFlow::SkillguardScan::Definition::REFERENCE
        )
      end
      strong_memoize_attr :available?

      # @note Set up in Security configuration: a SkillGuard scan profile with its default-branch pipeline trigger is
      #   attached to the project, or to a project of the group. Attaching it is SkillGuard's on-switch. Without the
      #   trigger RunEligibility never starts a scan, so the card must not promise one.
      def configured?
        return false unless available?
        return container.security_scan_profile_for(:skillguard, trigger_type).present? if container.is_a?(::Project)

        group_skillguard_project_ids.any?
      end
      strong_memoize_attr :configured?

      # @note Attaching a scan profile is the same permission Security configuration checks.
      def can_configure?
        Ability.allowed?(user, :apply_security_scan_profiles, container)
      end

      # @note Where SkillGuard is set up: the project's Security configuration, or the SkillGuard page of the group's,
      #   which lists every project and how SkillGuard runs in it.
      def configure_path
        url_helpers = Gitlab::Routing.url_helpers
        return url_helpers.project_security_configuration_path(container) if container.is_a?(::Project)

        url_helpers.group_security_configuration_path(root_ancestor, anchor: SCANNER_PAGE_ANCHOR)
      end

      # @note Turned on for this container: foundational flows on, and SkillGuard among the selected flows. A project
      #   without its own selection inherits its group's.
      def enabled?
        return false unless available?
        return false unless container.duo_foundational_flows_enabled

        catalog_item_id.present? && container.enabled_flow_catalog_item_ids.include?(catalog_item_id)
      end
      strong_memoize_attr :enabled?

      # @note On a project dashboard: the top-level group selected SkillGuard, but the project's own settings turn it
      #   off (foundational flows off for the project, or its own flow selection without SkillGuard). The fix is in the
      #   project's settings, not the group's.
      def disabled_by_project?
        return false unless container.is_a?(::Project)
        return false if enabled?

        root_status.enabled?
      end
      strong_memoize_attr :disabled_by_project?

      # @note The project can turn SkillGuard back on itself: its own foundational flows toggle is off, its flow
      #   selection includes SkillGuard, and no group above it has locked that toggle. A project has no flow picker,
      #   so a selection without SkillGuard (a subgroup picked its own flows) is only changed in that subgroup.
      def project_fixable?
        return false unless disabled_by_project?
        return false if container.duo_foundational_flows_enabled
        return false unless container.enabled_flow_catalog_item_ids.include?(catalog_item_id)

        !container.project_setting.duo_foundational_flows_enabled_locked?
      end
      strong_memoize_attr :project_fixable?

      # @note A SkillGuard scan stored a report in scope: a SkillGuard analyzer status from a scan that did not fail,
      #   rather than from attaching the profile. A session that ends without a report, for example when its setup step
      #   fails, does not count, so the card never says "No risky skills found." for it.
      def scanned?
        return false unless scan_status_in_scope?

        skillguard_statuses.with_scan_report.exists?
      end
      strong_memoize_attr :scanned?

      # @note No SkillGuard scan in scope stored a report, and one failed. A project keeps one status per analyzer,
      #   so a failed scan overwrites an earlier success, and the card must not promise a first scan that never comes.
      def scan_failed?
        return false unless scan_status_in_scope?
        return false if scanned?

        skillguard_statuses.with_failed_scan.exists?
      end
      strong_memoize_attr :scan_failed?

      # @note Only the top-level group picks foundational flows. Group Owners hold update_duo_setting.
      def can_enable?
        Ability.allowed?(user, :update_duo_setting, root_ancestor)
      end

      # @note The page where the top-level group's GitLab Duo settings live on this deployment (the configuration page
      #   on GitLab.com, the group's general settings on Self-Managed and Dedicated).
      def settings_path
        root_ancestor.duo_settings_path
      end

      def can_enable_project?
        return false unless container.is_a?(::Project)

        Ability.allowed?(user, :update_duo_setting, container)
      end

      def project_settings_path
        return unless container.is_a?(::Project)

        Gitlab::Routing.url_helpers.edit_project_path(container, anchor: 'js-gitlab-duo-settings')
      end

      private

      attr_reader :container, :user

      def flow
        ::Ai::Catalog::FoundationalFlow.skillguard_scan_v1
      end

      def catalog_item_id
        flow.catalog_item&.id
      end
      strong_memoize_attr :catalog_item_id

      # @note The pipeline SkillGuard scans run on, the trigger RunEligibility requires.
      def trigger_type
        ::Ai::Catalog::FoundationalFlow::SkillguardScan::RunEligibility::TRIGGER_TYPE
      end

      def root_ancestor
        container.root_ancestor
      end

      # @note Projects of the group with a SkillGuard profile attached, capped at MAX_PLUCK. A larger group is checked
      #   on those projects only, so the card can only lean towards "no scan yet".
      def group_skillguard_project_ids
        return [] unless root_ancestor.licensed_feature_available?(:security_scan_profiles)

        profile_ids = ::Security::ScanProfile.not_deleted.by_namespace(root_ancestor).by_type(:skillguard)
          .with_trigger_type(trigger_type).scan_profile_ids
        return [] if profile_ids.empty?

        ::Security::ScanProfileProject.unarchived.for_scan_profiles(profile_ids).project_ids
      end
      strong_memoize_attr :group_skillguard_project_ids

      # @note A project's scans count while SkillGuard is set up and on for it. A group's count once any of its
      #   projects has the profile, even without SkillGuard in the group's flow selection, which a subgroup can
      #   replace. Foundational flows off for the group locks them off for every project, so old scans stop counting.
      def scan_status_in_scope?
        return false unless configured?
        return enabled? if container.is_a?(::Project)

        container.duo_foundational_flows_enabled
      end

      def skillguard_statuses
        project_ids = container.is_a?(::Project) ? [container.id] : group_skillguard_project_ids
        ::Security::AnalyzerProjectStatus.by_projects(project_ids).skillguard
      end

      def root_status
        self.class.new(root_ancestor, user)
      end
    end
  end
end
