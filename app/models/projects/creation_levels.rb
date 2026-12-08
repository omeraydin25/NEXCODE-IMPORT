# frozen_string_literal: true

module Projects
  class CreationLevels
    # @note The `default_project_creation` application setting can be overridden by the group's
    #   `project_creation_level`. A `nil` group setting means "not set" and inherits the application setting.
    def self.for_user(user)
      project_creation_allowed_on_levels = [
        ::Gitlab::Access::DEVELOPER_PROJECT_ACCESS,
        ::Gitlab::Access::MAINTAINER_PROJECT_ACCESS,
        ::Gitlab::Access::OWNER_PROJECT_ACCESS,
        nil
      ]

      if user.can_admin_all_resources?
        project_creation_allowed_on_levels << ::Gitlab::Access::ADMINISTRATOR_PROJECT_ACCESS
      end

      default_project_creation = ::Gitlab::CurrentSettings.default_project_creation
      prevent_project_creation_by_default = prevent_project_creation?(user, default_project_creation)

      # Remove nil (inherit) when the application setting is NO_ONE_PROJECT_ACCESS, or ADMINISTRATOR_PROJECT_ACCESS
      # and the user is not an admin. This hides groups without an explicit setting from the project creation dropdown.
      project_creation_allowed_on_levels.delete(nil) if prevent_project_creation_by_default

      project_creation_allowed_on_levels
    end

    def self.prevent_project_creation?(user, project_creation_setting)
      return true if project_creation_setting == ::Gitlab::Access::NO_ONE_PROJECT_ACCESS
      return false if Ability.allowed?(user, :admin_all_resources)

      project_creation_setting == ::Gitlab::Access::ADMINISTRATOR_PROJECT_ACCESS
    end
  end
end
