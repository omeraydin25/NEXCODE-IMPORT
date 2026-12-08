# frozen_string_literal: true

module Preloaders
  class UserMemberRolesInProjectsPreloader
    include Gitlab::Utils::StrongMemoize

    # Up to a page of projects usually also has its access levels checked, which load and share the same grants,
    # so the early check would only add queries. Global search passes every project the user can reach.
    MAX_PROJECTS_WITHOUT_EARLY_CHECK = 100

    attr_reader :projects, :user

    def initialize(projects:, user:)
      @projects = projects
      @user = user
    end

    def execute
      return {} if projects.blank? || user.blank?

      project_ids = projects.map { |project| project.respond_to?(:id) ? project.id : project }

      ::Gitlab::Instrumentation::Authz.measure do
        ::Gitlab::SafeRequestLoader.execute(
          resource_key: resource_key,
          resource_ids: project_ids,
          default_value: []
        ) do |project_ids|
          abilities_from_memberships(project_ids)
        end
      end
    end

    private

    # Root namespaces come from the traversal IDs the grants already loaded, so only the roots are queried.
    def custom_role_project_ids(project_ids)
      root_ids = ::Authz::ProjectGrantSources.new.project_rows(with_loaded_projects(project_ids))
        .transform_values { |row| row[:traversal_ids].first }
      roots = ::Namespace.id_in(root_ids.values.uniq).index_by(&:id)

      root_ids.filter_map { |project_id, root_id| project_id if custom_roles_enabled_on[roots[root_id]] }
    end

    # Skips custom roles on project shares, which project abilities have never applied.
    # Most users hold no custom role, so the early check skips loading grants, projects and licenses.
    def abilities_from_memberships(project_ids)
      if project_ids.size > MAX_PROJECTS_WITHOUT_EARLY_CHECK &&
          !::Authz::UserProjectGrants.custom_role_outside_project_shares?(user.id)
        return {}
      end

      grants_by_project = ::Authz::UserProjectGrants.new(user.id).for_projects(with_loaded_projects(project_ids))
      member_role_ids = grants_by_project.filter_map do |project_id, grants|
        ids = grants.filter_map { |grant| grant.member_role_id unless grant.source == :project_share }
        [project_id, ids] if ids.any?
      end.to_h

      return {} if member_role_ids.empty?

      member_role_ids.slice!(*custom_role_project_ids(member_role_ids.keys))

      return {} if member_role_ids.empty?

      log_statistics(project_ids)

      permissions = MemberRole.id_in(member_role_ids.values.flatten.uniq).pluck(:id, :permissions).to_h # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- bounded by the user's custom roles

      member_role_ids.transform_values do |ids|
        enabled = ids.flat_map { |id| permissions.fetch(id, {}).select { |_, value| value }.keys }

        enabled.map(&:to_sym) & enabled_project_permissions
      end
    end

    # Passes records given to the preloader rather than their IDs, so a namespace they already loaded isn't queried.
    def with_loaded_projects(project_ids)
      project_ids.map { |id| loaded_projects.fetch(id, id) }
    end

    def loaded_projects
      projects.grep(::Project).index_by(&:id)
    end
    strong_memoize_attr :loaded_projects

    def custom_roles_enabled_on
      Hash.new do |hash, namespace|
        hash[namespace] = namespace&.should_process_custom_roles?
      end
    end
    strong_memoize_attr :custom_roles_enabled_on

    def resource_key
      "member_roles_in_projects:user:#{user.id}"
    end

    def enabled_project_permissions
      MemberRole.all_customizable_project_permissions
    end
    strong_memoize_attr :enabled_project_permissions

    def log_statistics(project_ids)
      ::Gitlab::AppLogger.info(
        class: self.class.name,
        user_id: user.id,
        projects_count: project_ids.length
      )
    end
  end
end
