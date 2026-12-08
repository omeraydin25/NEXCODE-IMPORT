# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    # Searches the organization's users who hold no direct role on the
    # repository.
    class AssignableUsersResolver < ::Resolvers::BaseResolver
      include ::Gitlab::Graphql::Authorize::AuthorizeResource
      include ::ArtifactRegistry::MapsLookupErrors
      include ::Organizations::ChecksUserAutocompleteRateLimit
      include LooksAhead

      MAX_PAGE_SIZE = 100
      CURSOR_PATTERN = /\Au:([1-9]\d*)\z/

      extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1

      type ::Types::ArtifactRegistry::AssignableUserType.connection_type, null: true

      authorize :read_organization_user

      argument :search, GraphQL::Types::String,
        required: true,
        description: 'Search query for the name, username, or public email of the user. ' \
          'Must not be blank. Partial matches require at least 3 characters.'

      def resolve_with_lookahead(search:, first: nil, after: nil)
        raise ::Gitlab::Graphql::Errors::ArgumentError, '`search` must not be blank.' if search.blank?
        # The connection clamps a negative `first`, but only after this runs.
        raise ::Gitlab::Graphql::Errors::ArgumentError, '`first` must be a positive integer.' if first && first < 1

        cursor_user_id = decode_cursor(after)

        unless authorized_resource?(organization)
          raise_resource_not_available_error!(RESOURCE_ACCESS_ERROR, { code: ERROR_CODES[:permission_denied] })
        end

        check_search_rate_limit!(search)

        result = ::ArtifactRegistry::AssignableUsersService.new(
          current_user: current_user,
          organization: organization,
          repository_id: repository.id,
          search: search,
          page_size: [first, MAX_PAGE_SIZE].compact.min,
          after_user_id: cursor_user_id
        ).execute

        raise_lookup_error!(result) if result.error?

        organization_users = result.payload[:organization_users]
        associations = filtered_preloads
        if associations.present?
          ActiveRecord::Associations::Preloader.new(records: organization_users, associations: associations).call
        end

        ::Gitlab::Graphql::ExternallyPaginatedArray.new(
          nil, encode_cursor(result.payload[:next_cursor_id]), *organization_users
        )
      end

      private

      def repository
        @object
      end

      def organization
        repository.organization
      end

      def encode_cursor(user_id)
        Base64.urlsafe_encode64("u:#{user_id}") if user_id
      end

      def decode_cursor(cursor)
        return 0 if cursor.blank?

        digits = CURSOR_PATTERN.match(Base64.urlsafe_decode64(cursor))&.[](1)
        user_id = digits && Integer(digits, 10)
        unless user_id && user_id <= ::Gitlab::Database::MAX_BIGINT_VALUE
          raise ::Gitlab::Graphql::Errors::ArgumentError, 'Invalid cursor.'
        end

        user_id
      rescue ArgumentError
        raise ::Gitlab::Graphql::Errors::ArgumentError, 'Invalid cursor.'
      end

      def preloads
        { user: [:user] }
      end
    end
  end
end
