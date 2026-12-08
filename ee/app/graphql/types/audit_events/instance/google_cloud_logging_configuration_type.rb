# frozen_string_literal: true

module Types
  module AuditEvents
    module Instance
      class GoogleCloudLoggingConfigurationType < ::Types::BaseObject
        graphql_name 'InstanceGoogleCloudLoggingConfigurationType'
        description 'Stores instance level Google Cloud Logging configurations associated with IAM service accounts,' \
                    'used for generating access tokens.'
        authorize :read_audit_event_streaming_destination

        implements GoogleCloudLoggingConfigurationInterface
      end
    end
  end
end
