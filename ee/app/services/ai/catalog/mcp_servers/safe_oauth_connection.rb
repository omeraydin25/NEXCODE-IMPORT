# frozen_string_literal: true

module Ai
  module Catalog
    module McpServers
      # The oauth2 gem sends token requests through its own Faraday connection and follows
      # redirects itself, so every hop goes through UrlValidation and connects to the IP it validated.
      module SafeOauthConnection
        private

        def safe_connection_options
          timeout = ::Gitlab::Oauth::DynamicRegistrationClient::REQUEST_TIMEOUT

          {
            connection_opts: { request: { open_timeout: timeout, timeout: timeout } },
            connection_build: ->(builder) do
              builder.request(:url_encoded)
              builder.use(::Gitlab::Octokit::UrlValidation)
              builder.adapter(::Gitlab::Octokit::NetHttpAdapter)
            end
          }
        end
      end
    end
  end
end
