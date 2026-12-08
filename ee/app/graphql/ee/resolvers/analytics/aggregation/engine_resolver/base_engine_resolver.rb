# frozen_string_literal: true

module EE
  module Resolvers
    module Analytics
      module Aggregation
        module EngineResolver
          module BaseEngineResolver
            extend ::Gitlab::Utils::Override

            # Stable code the frontend keys the panel state off; the message is translated.
            WORKFORCE_UNIT_USER_LIMIT_CODE = 'WORKFORCE_UNIT_USER_LIMIT_EXCEEDED'

            private

            override :base_scope_options
            def base_scope_options(arguments)
              unit_gids = arguments.dig(:descendants_scope, :workforce_unit_ids)
              # An empty list selects no users, so only a missing argument skips the filter.
              return super if unit_gids.nil?

              result = ::Workforce::ResolveUnitUsersService.new(
                current_user, unit_gids,
                organization: ::Current.organization, token_authorizer: method(:token_reads_workforce_hierarchy?)
              ).execute

              if result.error?
                if result.reason == :too_many_users
                  raise ::Gitlab::Graphql::Errors::ArgumentError.new(
                    result.message, extensions: { code: WORKFORCE_UNIT_USER_LIMIT_CODE }
                  )
                end

                raise_resource_not_available_error!(result.message,
                  { code: ::Analytics::Aggregation::ResolvesAggregationSources::NOT_AUTHORIZED_CODE })
              end

              super.merge(user_ids: result.payload[:user_ids])
            end

            # @note The engine fields declare only their analytics permission. A directive cannot require a second
            #   permission only when `workforceUnitIds` is given, so this check stays manual.
            def token_reads_workforce_hierarchy?(group)
              response = ::Authz::Tokens::AuthorizeGranularScopesService.new( # rubocop:disable Gitlab/Authz/UseGranularTokenDirective -- see above
                boundaries: ::Authz::Boundary.for(group), permissions: :read_workforce_hierarchy,
                token: context[:access_token]
              ).execute
              return true if response.success?

              ::Current.add_granular_denied_permissions(response.payload[:denied_permissions])
              false
            end
          end
        end
      end
    end
  end
end
