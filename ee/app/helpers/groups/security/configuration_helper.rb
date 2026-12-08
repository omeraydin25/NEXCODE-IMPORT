# frozen_string_literal: true

module Groups
  module Security
    module ConfigurationHelper
      SCAN_COVERAGE_BANNER_SNOOZE_PERIOD = 35.days

      def group_security_configuration_data(group)
        duo_settings_path = duo_settings_path_for(group.root_ancestor)
        banner_payload = scan_coverage_banner_payload(group)
        can_apply_profiles = can?(current_user, :apply_security_scan_profiles, group)

        {
          namespace_id: group.root_ancestor.id,
          group_id: group.id,
          group_full_path: group.full_path,
          group_name: group.name,
          root_group_name: group.root_ancestor.name,
          security_inventory_path: group_security_inventory_path(group),
          can_read_attributes: can?(current_user, :read_security_attribute, group).to_s,
          # rubocop:disable Gitlab/Authz/PermissionCheck -- pre-existing check moved from SecurityFeaturesHelper
          can_manage_attributes: can?(current_user, :admin_security_attributes, group.root_ancestor).to_s,
          # rubocop:enable Gitlab/Authz/PermissionCheck
          can_read_scan_profiles: can?(current_user, :read_security_scan_profiles, group.root_ancestor).to_s,
          can_apply_profiles: can_apply_profiles.to_s,
          can_improve_scan_coverage_with_agent: can_improve_scan_coverage_with_agent?(group, can_apply_profiles).to_s,
          can_admin_root_group: duo_settings_path.present?.to_s,
          scan_coverage_banner: scan_coverage_banner_json(banner_payload),
          show_new_labels: ::Security::NavIndicator.show_new_labels?(user: current_user, namespace: group).to_s,
          duo_settings_path: duo_settings_path,
          credits_usage_path: credits_usage_path(group),
          group_owners_path: group_group_members_path(group.root_ancestor, max_role: "static-#{Gitlab::Access::OWNER}"),
          show_blsa_spotlight: show_blsa_spotlight?(group, banner_payload).to_s,
          root_group_id: group.root_ancestor.id,
          can_read_secrets: ::Sidebars::Groups::Menus::SecurityComplianceMenu.group_level_secrets_manager_available?(
            ::Sidebars::Groups::Context.new(current_user: current_user, container: group)
          ).to_s
        }
      end

      def scan_coverage_banner_payload(group)
        return unless ::Feature.enabled?(:security_profile_banner, group.root_ancestor)
        return unless ::Ability.allowed?(current_user, :apply_security_scan_profiles, group)
        return if scan_coverage_banner_dismissed?(group)

        result = ::Security::ScanCoverageBanners::GenerateContentService.new(group).execute
        result.payload if result.success?
      end

      private

      # @note The agent applies scan profiles, so the button shows only where the user can apply them and the
      #   Security Analyst agent is available. Turning the agent off doesn't turn off Agentic Chat.
      def can_improve_scan_coverage_with_agent?(group, can_apply_profiles)
        ::Feature.enabled?(:security_analyst_scan_coverage_button, group.root_ancestor) &&
          can_apply_profiles &&
          ::Ai::UserAuthorizer.for(current_user).foundational_agent_available?('security_analyst_agent', group)
      end

      # banner_payload is passed in so it's computed once per request, not once here and
      # again for the scan_coverage_banner field above.
      def show_blsa_spotlight?(group, banner_payload)
        root = group.root_ancestor

        ::Ai::Catalog::FoundationalFlow::BlSecurity::Definition.spotlight_eligible_for?(root) &&
          !current_user.dismissed_callout_for_group?(feature_name: :blsa_mythos_access_spotlight, group: root) &&
          banner_payload.nil?
      end

      def credits_usage_path(group)
        root_group = group.root_ancestor
        return unless can?(current_user, :read_usage_quotas, root_group)

        gitlab_credits_dashboard_path(root_group)
      end

      def scan_coverage_banner_json(banner_payload)
        banner_payload&.transform_keys { |k| k.to_s.camelize(:lower) }.to_json
      end

      def scan_coverage_banner_snooze_period
        SCAN_COVERAGE_BANNER_SNOOZE_PERIOD
      end

      def scan_coverage_banner_dismissed?(group)
        current_user.dismissed_callout_for_group?(
          feature_name: :scan_coverage_recommendation_banner,
          group: group,
          ignore_dismissal_earlier_than: scan_coverage_banner_snooze_period.ago
        )
      end
    end
  end
end
