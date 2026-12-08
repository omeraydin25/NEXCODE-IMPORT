# frozen_string_literal: true

require 'spec_helper'

# Each instance audit event streaming mutation checks one granular permission. The base classes'
# ready? checks call authorized_resource?(:global), so the declared permission is the one enforced.
RSpec.describe 'Instance audit event streaming mutation permissions', feature_category: :audit_events do
  using RSpec::Parameterized::TableSyntax

  where(:mutation_name, :permission) do
    'Instance::AmazonS3Configurations::Create'                  | :create_audit_event_streaming_destination
    'Instance::AmazonS3Configurations::Update'                  | :update_audit_event_streaming_destination
    'Instance::AmazonS3Configurations::Delete'                  | :delete_audit_event_streaming_destination
    'Instance::AuditEventStreamingDestinations::Create'         | :create_audit_event_streaming_destination
    'Instance::AuditEventStreamingDestinations::Update'         | :update_audit_event_streaming_destination
    'Instance::AuditEventStreamingDestinations::Delete'         | :delete_audit_event_streaming_destination
    'Instance::GoogleCloudLoggingConfigurations::Create'        | :create_audit_event_streaming_destination
    'Instance::GoogleCloudLoggingConfigurations::Update'        | :update_audit_event_streaming_destination
    'Instance::GoogleCloudLoggingConfigurations::Destroy'       | :delete_audit_event_streaming_destination
    'Instance::NamespaceFilters::Create'                        | :update_audit_event_streaming_destination
    'Instance::NamespaceFilters::Delete'                        | :update_audit_event_streaming_destination
    'Instance::EventTypeFilters::Create'                        | :update_audit_event_streaming_destination
    'Instance::EventTypeFilters::Delete'                        | :update_audit_event_streaming_destination
    'InstanceExternalAuditEventDestinations::Create'            | :create_audit_event_streaming_destination
    'InstanceExternalAuditEventDestinations::Update'            | :update_audit_event_streaming_destination
    'InstanceExternalAuditEventDestinations::Destroy'           | :delete_audit_event_streaming_destination
    'Streaming::InstanceEventTypeFilters::Create'               | :update_audit_event_streaming_destination
    'Streaming::InstanceEventTypeFilters::Destroy'              | :update_audit_event_streaming_destination
    'Streaming::InstanceHeaders::Create'                        | :update_audit_event_streaming_destination
    'Streaming::InstanceHeaders::Update'                        | :update_audit_event_streaming_destination
    'Streaming::InstanceHeaders::Destroy'                       | :update_audit_event_streaming_destination
  end

  with_them do
    it 'requires only its own permission' do
      mutation = "Mutations::AuditEvents::#{mutation_name}".constantize

      expect(mutation.required_permissions).to contain_exactly(permission)
    end
  end
end
