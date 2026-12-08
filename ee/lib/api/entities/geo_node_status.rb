# frozen_string_literal: true

module API
  module Entities
    class GeoNodeStatus < Grape::Entity
      include ::API::Helpers::RelatedResourcesHelpers
      include ActionView::Helpers::NumberHelper

      expose :geo_node_id, documentation: { type: 'Integer', format: 'int64' }

      # GeoNodeStatus#convert_status_value allows only these two kinds of field names, and returns nil for nil.
      ::GeoNodeStatus::RESOURCE_STATUS_FIELDS.each do |field|
        expose field, documentation: { type: field.end_with?('_enabled') ? 'Boolean' : 'Integer', nullable: true }
      end

      ::GeoNodeStatus.percentage_methods.each do |method_name|
        expose method_name do |node|
          number_to_percentage(node[method_name], precision: 2)
        end
      end

      include ::API::Entities::Geo::DeprecatedReplicableStatusFields

      # Aliased from :project_count
      expose :repositories_count, documentation: { type: 'Integer', nullable: true }

      expose :replication_slots_count, documentation: { type: 'Integer', nullable: true }
      expose :replication_slots_used_count, documentation: { type: 'Integer', nullable: true }

      expose :healthy?, as: :healthy, documentation: { type: 'Boolean' }
      expose :health do |node|
        node.healthy? ? 'Healthy' : node.health
      end
      expose :health_status
      expose :missing_oauth_application, documentation: { type: 'Boolean' }

      expose :db_replication_lag_seconds, documentation: { type: 'Integer', nullable: true }

      expose :container_repositories_replication_enabled, documentation: { type: 'Boolean', nullable: true }

      expose :replication_slots_max_retained_wal_bytes,
        documentation: { type: 'Integer', format: 'int64', nullable: true }

      expose :repositories_checked_count, documentation: { type: 'Integer', nullable: true }
      expose :repositories_checked_failed_count, documentation: { type: 'Integer', nullable: true }

      expose :last_event_id, documentation: { type: 'Integer', format: 'int64', nullable: true }
      expose :last_event_timestamp, documentation: { type: 'Integer' }
      expose :cursor_last_event_id, documentation: { type: 'Integer', format: 'int64', nullable: true }
      expose :cursor_last_event_timestamp, documentation: { type: 'Integer' }

      expose :last_successful_status_check_timestamp, documentation: { type: 'Integer' }

      expose :version
      expose :revision

      expose :selective_sync_type

      # Deprecated: remove in API v5. We use selective_sync_type instead now.
      expose :namespaces, using: ::API::Entities::NamespaceBasic, documentation: {
        type: 'API::Entities::NamespaceBasic',
        is_array: true,
        desc: 'Namespaces selected for selective synchronization. Deprecated. Use `selective_sync_type` instead.'
      }

      expose :updated_at

      # We load GeoNodeStatus data in two ways:
      #
      # 1. Directly by asking a Geo node via an API call
      # 2. Via cached state in the database
      #
      # We don't yet cached the state of the shard information in the database, so if
      # we don't have this information omit from the serialization entirely.
      expose :storage_shards, using: StorageShardEntity, documentation: { is_array: true }, if: ->(status, _options) do
        status.storage_shards.present?
      end

      expose :storage_shards_match?, as: :storage_shards_match, documentation: { type: 'Boolean' }

      expose :_links do
        expose :self do |geo_node_status|
          expose_url api_v4_geo_nodes_status_path(id: geo_node_status.geo_node_id)
        end

        expose :node do |geo_node_status|
          expose_url api_v4_geo_nodes_path(id: geo_node_status.geo_node_id)
        end
      end

      private

      def namespaces
        object.geo_node.namespaces
      end

      def missing_oauth_application
        object.geo_node.missing_oauth_application?
      end
    end
  end
end
