# frozen_string_literal: true

module EE
  module Gitlab
    module Middleware
      module ReadOnly
        module Controller
          extend ::Gitlab::Utils::Override

          ALLOWLISTED_GEO_ROUTES = {
            'admin/geo/nodes' => %w[update]
          }.freeze

          ALLOWLISTED_GEO_ROUTES_TRACKING_DB = {
            'admin/geo/projects' => %w[destroy resync reverify resync_all reverify_all],
            'admin/geo/uploads' => %w[destroy]
          }.freeze

          ALLOWLISTED_GIT_READ_WRITE_ROUTES = {
            'repositories/git_http' => %w[git_upload_pack git_receive_pack]
          }.freeze

          ALLOWLISTED_GIT_LFS_LOCKS_ROUTES = {
            'repositories/lfs_locks_api' => %w[verify create unlock]
          }.freeze

          ALLOWLISTED_SIGN_OUT_ROUTES = {
            'sessions' => %w[destroy]
          }.freeze

          ALLOWLISTED_SIGN_IN_ROUTES = {
            'sessions' => %w[create],
            'oauth/tokens' => %w[create]
          }.freeze

          ALLOWLISTED_SSO_SIGN_IN_CONTROLLERS = [
            'omniauth_callbacks',
            'ldap/omniauth_callbacks'
          ].freeze

          private

          override :allowlisted_routes

          # In addition to routes allowed in FOSS, allow:
          #
          # - on both Geo primary and secondary
          #    - geo node update route
          #    - geo resync designs route
          #    - geo custom sign_out route
          #    - jwt auth route
          # - on Geo primary
          #    - geo node status update route
          # - on Geo secondary with maintenance mode off
          #    - git write routes
          #
          # @return [Boolean] true whether current route is in allow list.
          def allowlisted_routes
            allowed = super ||
              geo_node_update_route? ||
              geo_resync_designs_route? ||
              geo_sign_out_route? ||
              admin_settings_update? ||
              geo_node_status_update_route? ||
              geo_graphql_query? ||
              jwt_auth_route?

            return true if allowed
            return sign_in_route? if ::Gitlab.maintenance_mode?
            return false unless ::Gitlab::Geo.secondary?

            git_write_routes
          end

          def git_write_routes
            geo_proxy_git_http_route? || lfs_locks_route?
          end

          def admin_settings_update?
            return false if ::Gitlab::Geo.secondary?

            request.path.start_with?(url_with_relative_root('api/v4/application/settings'),
              url_with_relative_root('admin/application_settings/general'))
          end

          def geo_node_update_route?
            # Calling route_hash may be expensive. Only do it if we think there's a possible match
            return false unless request.path.start_with?(url_with_relative_root('admin/geo/'))

            controller = route_hash[:controller]
            action = route_hash[:action]

            if ALLOWLISTED_GEO_ROUTES[controller]&.include?(action)
              !database_receives_replication?
            else
              ALLOWLISTED_GEO_ROUTES_TRACKING_DB[controller]&.include?(action)
            end
          end

          # @note A streaming standby is read-only, but an LR subscriber's database is always writable, so it
          #   still receives replication until its subscription is gone.
          # @return [Boolean] false on a primary or a failed-over secondary
          def database_receives_replication?
            return true unless ::ApplicationRecord.database.primary?
            return false unless ::Gitlab::Geo::LogicalReplication.configured?

            ::Gitlab::Geo::LogicalReplication.subscription_names.any?
          end

          def geo_proxy_git_http_route?
            return unless request_path.end_with?('.git/git-receive-pack')

            ALLOWLISTED_GIT_READ_WRITE_ROUTES[route_hash[:controller]]&.include?(route_hash[:action])
          end

          def geo_resync_designs_route?
            ::Gitlab::Middleware::ReadOnly::API_VERSIONS.any? do |version|
              request.path.include?("/api/v#{version}/geo_replication")
            end
          end

          def geo_sign_out_route?
            return unless request_path.start_with?(url_with_relative_root('users/auth/geo/sign_out'))

            ALLOWLISTED_SIGN_OUT_ROUTES[route_hash[:controller]]&.include?(route_hash[:action])
          end

          def geo_node_status_update_route?
            ::Gitlab::Middleware::ReadOnly::API_VERSIONS.any? do |version|
              request.path.include?("/api/v#{version}/geo/status")
            end
          end

          def geo_graphql_query?
            request.post? && ::Gitlab::Middleware::ReadOnly::API_VERSIONS.any? do |version|
              request.path.include?("/api/v#{version}/geo/graphql")
            end
          end

          def sign_in_route?
            return unless request.post?

            is_regular_sign_in_route = request.path.start_with?(
              url_with_relative_root('users/sign_in'),
              url_with_relative_root('oauth/token'),
              url_with_relative_root('users/auth/geo/sign_in')
            ) && ALLOWLISTED_SIGN_IN_ROUTES[route_hash[:controller]]&.include?(route_hash[:action])
            is_sso_callback_route = request.path.start_with?(url_with_relative_root('users/auth/')) &&
              ALLOWLISTED_SSO_SIGN_IN_CONTROLLERS.include?(route_hash[:controller])

            is_regular_sign_in_route || is_sso_callback_route
          end

          def lfs_locks_route?
            # Calling route_hash may be expensive. Only do it if we think there's a possible match
            unless request_path.end_with?('/info/lfs/locks', '/info/lfs/locks/verify') ||
                %r{/info/lfs/locks/\d+/unlock\z}.match?(request_path)
              return false
            end

            ALLOWLISTED_GIT_LFS_LOCKS_ROUTES[route_hash[:controller]]&.include?(route_hash[:action])
          end

          def jwt_auth_route?
            request.post? && request.path.start_with?(url_with_relative_root('jwt/auth'))
          end

          def url_with_relative_root(path)
            File.join(relative_url, path)
          end

          override :read_only?
          def read_only?
            ::Gitlab.maintenance_mode? || super
          end

          override :handle_read_only_error
          def handle_read_only_error
            return service_unavailable_maintenance_response if ::Gitlab.maintenance_mode?

            super
          end

          def service_unavailable_maintenance_response
            error_response(503, ::Gitlab::MaintenanceModeHelper.maintenance_mode_message, { 'Retry-After' => '900' })
          end
        end
      end
    end
  end
end
