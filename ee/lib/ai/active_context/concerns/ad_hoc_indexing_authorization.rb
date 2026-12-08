# frozen_string_literal: true

module Ai
  module ActiveContext
    module Concerns
      module AdHocIndexingAuthorization
        extend ActiveSupport::Concern

        protected

        # Checks whether the user can trigger ad hoc indexing for the project.
        # On self-managed, any user can. On SaaS, only members of the project's root namespace can.
        #
        # @param user [User] the user running the search
        # @param project [Project] the project to index
        # @return [Boolean]
        def user_authorized_for_ad_hoc_indexing?(user, project)
          return true unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

          return member_under_personal_namespace?(user, project) if project.root_namespace.user_namespace?

          member_under_root_namespace?(user, project)
        end

        # Personal namespace: the owner or a member of the project
        def member_under_personal_namespace?(user, project)
          project.team.member?(user)
        end

        # Group namespace: the user is not banned from the root group, AND
        # - is a member of the root group or any of its subgroups, OR
        # - has the root group in their root groups (through a project or a group share)
        def member_under_root_namespace?(user, project)
          root_namespace = project.root_namespace
          return false if user.banned_from_namespace?(root_namespace)
          return true if root_namespace.member_of_self_or_descendant?(user)

          # Cached per user for 10 minutes and shared with Duo access checks
          ::Ai::UserAuthorizer.for(user).gitlab_com_root_group_ids.to_a.include?(root_namespace.id)
        end
      end
    end
  end
end
