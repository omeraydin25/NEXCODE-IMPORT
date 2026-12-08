# frozen_string_literal: true

module Resolvers
  module GitlabSubscriptions
    class PreviewBillableUserChangeResolver < BaseResolver
      include Gitlab::Graphql::Authorize::AuthorizeResource

      RATE_LIMIT_KEY = :gitlab_subscriptions_preview_billable_user_change

      type Types::GitlabSubscriptions::PreviewBillableUserChangeType, null: true

      argument :add_group_id, GraphQL::Types::Int, required: false, description: 'Group ID to add.'
      argument :add_user_emails, [GraphQL::Types::String], required: false, description: 'User email addresses to add.'
      argument :add_user_ids, [GraphQL::Types::Int], required: false, description: 'User IDs to add.'
      argument :member_role_id, GraphQL::Types::Int,
        required: false, description: 'Custom role assigned to the users.'
      argument :role, Types::GitlabSubscriptions::UserRoleEnum, required: true,
        description: 'Role of users being added to group.'

      # Billable users are counted on the top-level group, which is also what the user check reads.
      authorize_granular_token permissions: :read_billable_member, boundary: :root_ancestor, boundary_type: :group

      def resolve(**args)
        authorize!
        check_rate_limit!

        result = ::GitlabSubscriptions::PreviewBillableUserChangeService.new(
          current_user: current_user,
          target_namespace: top_level_namespace,
          **args
        ).execute

        raise GraphQL::ExecutionError, result[:error] unless result[:success]

        result[:data]
      end

      def ready?(**args)
        if args.values_at(:add_user_ids, :add_user_emails, :add_group_id).compact.blank?
          raise Gitlab::Graphql::Errors::ArgumentError,
            'Must provide "addUserIds", "addUserEmails" or "addGroupId" argument'
        end

        super
      end

      private

      def authorize!
        return if Ability.allowed?(current_user, :read_billable_member, top_level_namespace)

        raise_resource_not_available_error!
      end

      def check_rate_limit!
        return unless throttled?

        raise ::Gitlab::Graphql::Errors::RateLimitedError.new(
          ::Gitlab::ApplicationRateLimiter.throttled_error_message,
          limit: RATE_LIMIT_KEY
        )
      end

      def throttled?
        scope = { user: current_user }
        request = context[:request]

        if request
          ::Gitlab::ApplicationRateLimiter.throttled_request?(request, current_user, RATE_LIMIT_KEY, scope: scope)
        else
          ::Gitlab::ApplicationRateLimiter.throttled?(RATE_LIMIT_KEY, scope: scope)
        end
      end

      def top_level_namespace
        @top_level_namespace ||= object.root_ancestor
      end
    end
  end
end
