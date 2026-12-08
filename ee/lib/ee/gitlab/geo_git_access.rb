# frozen_string_literal: true

module EE
  module Gitlab
    module GeoGitAccess
      include ::Gitlab::ConfigHelper
      include ::EE::GitlabRoutingHelper # rubocop: disable Cop/InjectEnterpriseEditionModule
      extend ::Gitlab::Utils::Override

      def geo_custom_ssh_action
        payload = {
          'action' => 'geo_proxy_to_primary',
          'data' => {
            'primary_repo' => primary_http_repo_internal_url,
            'geo_proxy_fetch_ssh_direct_to_primary' => ::Feature.enabled?(
              :geo_proxy_fetch_ssh_to_primary
            ),
            'geo_proxy_push_ssh_direct_to_primary' => ::Feature.enabled?(
              :geo_proxy_push_ssh_to_primary
            ),
            'request_headers' => proxy_direct_to_primary_headers
          }
        }

        ::Gitlab::GitAccessResult::CustomAction.new(payload, messages)
      end

      def forward_ssh_git_request_to_primary?
        return false unless protocol == 'ssh'
        return false unless ::Gitlab::Database.read_only?
        return false unless ::Gitlab::Geo.secondary_with_primary?

        receive_pack? || upload_pack_and_out_of_date?
      end

      private

      def upload_pack_and_out_of_date?
        return false unless project

        upload_pack? && geo_repository_out_of_date?(project)
      end

      def geo_repository_out_of_date?(project)
        # The return value must be already cached in RequestStore to ensure a consistent request
        ::Geo::ProjectRepositoryRegistry.repository_out_of_date?(project.id, true)
      end

      def proxy_direct_to_primary_headers
        proxy_direct_to_primary_base_request.headers
      end

      def proxy_direct_to_primary_base_request
        ::Gitlab::Geo::BaseRequest.new({
          scope: auth_scope,
          gl_id: actor_gl_id
        })
      end

      # @param [User, Key] actor a user or key which responds to `id`
      def actor_gl_id
        "#{actor_gl_id_prefix}-#{actor.id}"
      end

      def actor_gl_id_prefix
        if key? || deploy_key?
          'key'
        elsif actor.is_a?(User)
          'user'
        elsif geo?
          raise ::Gitlab::GitAccess::ForbiddenError,
            "Unexpected actor :geo. Secondary sites don't receive Git requests from other Geo sites."
        elsif ci?
          raise ::Gitlab::GitAccess::ForbiddenError,
            'Unexpected actor :ci. CI requests use Git over HTTP.'
        else
          raise ::Gitlab::GitAccess::ForbiddenError,
            'Unknown type of actor'
        end
      end

      def auth_scope
        URI.parse(primary_http_repo_internal_url).path.gsub(%r{^/|\.git$}, '')
      end

      def messages
        messages = ::Gitlab::Geo.interacting_with_primary_message(primary_ssh_url_to_repo).split("\n")
        lag_message = current_replication_lag_message

        return messages unless lag_message

        messages + ['', lag_message]
      end

      def primary_http_repo_internal_url
        geo_primary_http_internal_url_to_repo(container)
      end

      def primary_ssh_url_to_repo
        geo_primary_ssh_url_to_repo(container)
      end

      def current_replication_lag_message
        return unless ::Gitlab::Geo.secondary?
        return if current_replication_lag.nil? || current_replication_lag == 0

        "Current replication lag: #{current_replication_lag} seconds"
      end

      def current_replication_lag
        @current_replication_lag ||= ::Gitlab::Geo::HealthCheck.new.db_replication_lag_seconds
      end
    end
  end
end
