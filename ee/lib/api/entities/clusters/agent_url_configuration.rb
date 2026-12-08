# frozen_string_literal: true

module API
  module Entities
    module Clusters
      class AgentUrlConfiguration < Grape::Entity
        expose :id, documentation: {
          type: 'Integer', format: 'int64', example: 1, desc: 'ID of the URL configuration.'
        }
        expose :agent_id, documentation: {
          type: 'Integer', format: 'int64', example: 1, desc: 'ID of the agent the URL configuration belongs to.'
        }
        expose :url, documentation: { type: 'String', desc: 'Agent URL for this URL configuration.' }
        expose :public_key, documentation: {
          type: 'String', desc: 'Base64-encoded public key, if JWT authentication is used.'
        }
        expose :client_cert, documentation: {
          type: 'String', desc: 'Client certificate in PEM format, if mTLS authentication is used.'
        }
        expose :ca_cert, documentation: {
          type: 'String', desc: 'CA certificate in PEM format to verify the agent endpoint.'
        }
        expose :tls_host, documentation: {
          type: 'String', desc: 'TLS host name to verify the server name in the agent endpoint.'
        }

        def public_key
          return unless object.public_key

          Base64.strict_encode64(object.public_key)
        end
      end
    end
  end
end
