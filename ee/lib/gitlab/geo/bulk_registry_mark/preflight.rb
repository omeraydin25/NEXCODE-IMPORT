# frozen_string_literal: true

module Gitlab
  module Geo
    module BulkRegistryMark
      # Stops a bulk mark before it reads anything when Geo itself would not sync the data
      # types on this site, so the bulk path never marks rows that Geo would leave alone.
      class Preflight
        Error = Class.new(StandardError)

        # @param [String] geo_node_name the name of the Geo site the caller expects to run on
        # @param [Array<String>] data_types keys of BulkRegistryMark::DATA_TYPES
        def initialize(geo_node_name:, data_types:)
          @geo_node_name = geo_node_name
          @data_types = data_types
        end

        # @raise [Error] with the reason when the bulk mark must not run
        def check!
          check_node!
          data_types.each { |data_type| check_data_type!(data_type) }
        end

        private

        attr_reader :geo_node_name, :data_types

        def check_node!
          node = ::Gitlab::Geo.current_node
          raise Error, 'This site is not a Geo secondary' unless node&.secondary?

          if node.name != geo_node_name
            raise Error, "GEO_NODE_NAME is #{geo_node_name.inspect}, but this site is #{node.name.inspect}"
          end

          unless node.sync_object_storage?
            raise Error, 'Object storage replication (sync_object_storage) is off for this site'
          end

          raise Error, 'Selective sync is enabled for this site' if node.selective_sync?
        end

        def check_data_type!(data_type)
          classes = BulkRegistryMark::DATA_TYPES.fetch(data_type) { raise Error, "Unknown data type #{data_type.inspect}" }
          replicator = classes[:replicator].constantize
          uploader = classes[:uploader].constantize

          raise Error, "Replication is disabled for #{data_type}" unless replicator.replication_enabled?
          # The checks of Geo's own skip download path (VerifiableReplicator#ok_to_skip_download?): a row marked
          # verified here is only safe if Geo verifies it again later, and only immutable data can be matched by
          # its listed size.
          raise Error, "Verification is disabled for #{data_type}" unless replicator.verification_enabled?
          raise Error, "#{data_type} is mutable" if replicator.new.mutable?
          raise Error, "Object storage is not enabled for #{data_type}" unless uploader.object_store_enabled?
          return if uploader.object_store_config.aws?

          raise Error, "Object storage for #{data_type} is not S3 (AWS provider)"
        end
      end
    end
  end
end
