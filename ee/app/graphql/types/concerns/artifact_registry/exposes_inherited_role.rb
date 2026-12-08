# frozen_string_literal: true

module ArtifactRegistry
  # The including type calls `inherited_role_field` and supplies the user and the organization:
  #
  #   def inherited_role_user_id      # nil answers `null` without a read
  #   def inherited_role_organization
  module ExposesInheritedRole
    extend ActiveSupport::Concern

    MAX_USERS = ::ArtifactRegistry::LookupInheritedRolesService::MAX_ASSIGNEES

    class_methods do
      def inherited_role_field(token_note:, directives: {})
        field :inherited_role, ::Types::ArtifactRegistry::RoleEnum,
          null: true,
          experiment: { milestone: '19.7' },
          directives: directives,
          description: 'Role the user holds on the Artifact Registry namespace of the organization, ' \
            'which applies to every repository in it. `null` when they hold none. ' \
            "#{token_note} " \
            'The current user is answered for every viewer. ' \
            'For other users, `null` unless the current user is an organization owner or an ' \
            'Artifact Admin on the namespace. ' \
            'On failure a top-level error carries `extensions.code`: ' \
            '`denied`, `unavailable`, `invalid_request`, or `unknown`. ' \
            "When the current user can read other users' roles, an operation that reads the field " \
            "for more than #{MAX_USERS} users fails with `invalid_request`."
      end
    end

    # @raise [Gitlab::Graphql::Errors::ResourceNotAvailable] when the roles cannot be read
    def inherited_role
      user_id = inherited_role_user_id&.to_s
      return unless user_id

      ::Gitlab::Graphql::Lazy.with_value(inherited_roles_result(user_id)) do |result|
        if result.error?
          code = ::ArtifactRegistry::MapsLookupErrors::ERROR_CODES.fetch(result.reason, 'unknown')
          raise ::Gitlab::Graphql::Errors::ResourceNotAvailable.new(result.message, extensions: { code: code })
        end

        result.payload[:inherited_roles][user_id]
      end
    end

    private

    # @note BatchLoader groups by this block and the key, so every type must come through here.
    def inherited_roles_result(user_id)
      BatchLoader::GraphQL.for(user_id)
        .batch(key: [current_user, inherited_role_organization]) do |ids, loader, args|
        user, organization = args[:key]
        result = ::ArtifactRegistry::LookupInheritedRolesService.new(
          current_user: user, organization: organization, assignee_ids: ids
        ).execute

        ids.each { |id| loader.call(id, result) }
      end
    end
  end
end
