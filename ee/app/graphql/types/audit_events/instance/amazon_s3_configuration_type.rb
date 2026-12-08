# frozen_string_literal: true

module Types
  module AuditEvents
    module Instance
      class AmazonS3ConfigurationType < ::Types::BaseObject
        graphql_name 'InstanceAmazonS3ConfigurationType'
        description 'Stores instance level Amazon S3 configurations for audit event streaming.'
        authorize :read_audit_event_streaming_destination

        implements AmazonS3ConfigurationInterface
      end
    end
  end
end
