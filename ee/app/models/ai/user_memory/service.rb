# frozen_string_literal: true

module Ai
  module UserMemory
    # Routing, read, and write operations for per-user AI memory.
    # SaaS: scoped to root namespace. Self-managed: scoped to organization.
    class Service
      def initialize(user)
        @user = user
      end

      def container(scope = nil)
        return unless ::Feature.enabled?(:duo_user_memory, user)
        return unless scope

        unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)
          organization = organization_for(scope)
          return unless organization && ::Organizations::OrganizationUser.member?(organization, user)

          return organization
        end

        return unless root_group?(scope) ? root_access_allowed?(scope) : can_read_scope?(scope)

        root = scope.root_ancestor
        return unless ::Ai::UserAuthorizer.for(user).authorized_root_namespace?(root)

        root
      end

      def read(scope = nil)
        find(scope)&.content
      end

      def find(scope = nil)
        return unless ::Feature.enabled?(:duo_user_memory, user)

        target = container(scope)
        return unless target

        find_memory(target)
      end

      # @note Feature flag is enforced here, not only at the caller boundary.
      # @yieldparam stored [String, nil] the stored content, read under a row lock; raise to cancel the write
      def write!(scope, content)
        raise ArgumentError, 'scope is required' unless scope

        unless ::Feature.enabled?(:duo_user_memory, user)
          raise ArgumentError, 'duo_user_memory feature flag is disabled'
        end

        target = container(scope)
        raise ArgumentError, 'unable to resolve memory container for scope' unless target

        if content.nil?
          scoped_relation(target).delete_all
          return
        end

        retried = false

        begin
          relation = scoped_relation(target)

          relation.transaction do
            record = relation.lock.find_or_initialize_by({})
            yield record.content if block_given?
            record.content = content
            record.save!
            record
          end
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
          raise if retried
          raise unless e.is_a?(ActiveRecord::RecordNotUnique) || uniqueness_violation?(e)

          retried = true
          retry
        end
      end

      private

      attr_reader :user

      def find_memory(target)
        scoped_relation(target).take
      end

      def scoped_relation(target)
        if target.is_a?(::Namespace)
          user.namespace_ai_user_memories.where(namespace: target)
        else
          user.organization_ai_user_memories.where(organization: target)
        end
      end

      def organization_for(scope)
        return scope if scope.is_a?(::Organizations::Organization)

        scope.organization if can_read_scope?(scope)
      end

      def root_group?(scope)
        scope.is_a?(::Group) && scope.root?
      end

      # @note Keeps the SSO and IP restrictions that GroupPolicy applies through read_group.
      def root_access_allowed?(root)
        !::Gitlab::Auth::GroupSaml::SsoEnforcer.access_restricted?(user: user, resource: root) &&
          ::Gitlab::IpRestriction::Enforcer.new(root).allows_current_ip?
      end

      def can_read_scope?(scope)
        case scope
        when ::Project
          !scope.root_ancestor.user_namespace? && Ability.allowed?(user, :read_project, scope)
        when ::Group
          Ability.allowed?(user, :read_group, scope)
        else
          false
        end
      end

      def uniqueness_violation?(error)
        error.is_a?(ActiveRecord::RecordInvalid) &&
          error.record.errors.where(:user_id, :taken).any?
      end
    end
  end
end
