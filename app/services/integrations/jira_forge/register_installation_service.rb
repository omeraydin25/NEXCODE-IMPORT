# frozen_string_literal: true

module Integrations
  module JiraForge
    # Registers the Forge identity of an existing Connect installation: the Forge
    # installation id, site id and Jira API base URL from a verified Forge
    # Invocation Token. The app sends the Connect client key, because a row
    # that predates Forge holds no Forge identifier to look it up by.
    class RegisterInstallationService
      include Gitlab::Utils::Executable

      TENANT_INFO_PATH = '/_edge/tenant_info'
      TENANT_INFO_TIMEOUT_SECONDS = 5

      def initialize(forge_token, organization_id:, client_key:)
        @forge_token = forge_token
        @organization_id = organization_id
        @client_key = client_key
      end

      def execute
        installation = find_installation
        # Not 404: the app reads a 404 as a GitLab version without this endpoint.
        return error('Installation not found', :unprocessable_entity) unless installation
        return error('Installation belongs to another Jira site', :conflict) if other_site?(installation)
        return error('Installation holds another Forge installation id', :conflict) if other_forge_id?(installation)

        if installation.update(attributes)
          ServiceResponse.success(payload: { installation: installation })
        else
          error(installation.errors.full_messages.to_sentence, :unprocessable_entity)
        end
      rescue ActiveRecord::RecordNotUnique
        error('Forge installation id is already taken', :unprocessable_entity)
      rescue Cells::TransactionRecord::Error
        error(installation.errors.full_messages.to_sentence, :unprocessable_entity)
      end

      private

      attr_reader :forge_token, :organization_id, :client_key

      def find_installation
        return if forge_token.installation_id.blank?

        JiraConnectInstallation.find_by_forge_installation_xid_and_organization_id(
          forge_token.installation_id, organization_id
        ) || installation_by_client_key
      end

      def installation_by_client_key
        return if client_key.blank?

        JiraConnectInstallation.find_by_client_key_and_organization_id(client_key, organization_id)
      end

      def other_site?(installation)
        return installation.cloud_id != forge_token.cloud_id if installation.cloud_id.present?
        return other_site_url?(installation) if forge_token.site_url.present?

        site_cloud_id = tenant_cloud_id(installation.base_url)
        site_cloud_id.blank? || site_cloud_id != forge_token.cloud_id
      end

      def other_site_url?(installation)
        host = url_host(forge_token.site_url)
        host.blank? || host != url_host(installation.base_url)
      end

      # @note A Connect row from before cloud ids holds only its base URL. Jira
      #   names the cloud id of a site at this public endpoint.
      def tenant_cloud_id(base_url)
        return if base_url.blank?

        response = Gitlab::HTTP.get(URI.join(base_url, TENANT_INFO_PATH).to_s, timeout: TENANT_INFO_TIMEOUT_SECONDS)
        return unless response.success?

        body = Gitlab::Json.safe_parse(response.body)
        body['cloudId'] if body.is_a?(Hash)
      rescue *Gitlab::HTTP_V2::HTTP_ERRORS, Net::HTTPHeaderSyntaxError, Zlib::Error,
        URI::InvalidURIError, JSON::ParserError
        nil
      end

      def url_host(url)
        URI.parse(url.to_s).host&.downcase
      rescue URI::InvalidURIError
        nil
      end

      # @note A reinstall changes the Forge installation id. Only the installed
      #   event, which Jira signs, may replace it.
      def other_forge_id?(installation)
        installation.forge_installation_xid.present? &&
          installation.forge_installation_xid != forge_token.installation_id
      end

      def attributes
        {
          forge_installation_xid: forge_token.installation_id,
          cloud_id: forge_token.cloud_id,
          jira_api_base_url: forge_token.api_base_url
        }.compact
      end

      def error(message, reason)
        ServiceResponse.error(message: message, reason: reason)
      end
    end
  end
end
