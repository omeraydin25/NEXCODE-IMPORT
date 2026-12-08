# frozen_string_literal: true

module Import
  module Offline
    module Exports
      # Uploads a small JSON file for a finished relation export so the import side can
      # read the object count, and tell an empty relation apart from a missing export file.
      class WriteRelationMetadataService
        TMPDIR_SEGMENT = 'offline_relation_metadata'

        # @param export [BulkImports::Export] a finished relation export; a no-op unless it is offline
        def initialize(export)
          @export = export
        end

        def execute
          return ServiceResponse.error(message: 'Export is not part of an offline export') unless export.offline?

          client = storage_client
          object_key = metadata_object_key

          validate_upload_url!(client.request_url(object_key))

          Dir.mktmpdir(TMPDIR_SEGMENT) do |tmpdir|
            local_path = File.join(tmpdir, "#{export.relation}#{ObjectKeyBuilder::RELATION_METADATA_EXTENSION}")
            File.write(local_path, Gitlab::Json.dump(metadata_hash))

            client.store_file(object_key, local_path)
          end

          ServiceResponse.success
        end

        private

        attr_reader :export

        def metadata_hash
          {
            status: ObjectKeyBuilder::RELATION_METADATA_FINISHED_STATUS,
            total_objects_count: export.total_objects_count
          }
        end

        def metadata_object_key
          ObjectKeyBuilder.new(configuration).upload_relation_metadata_object_key(
            portable: export.portable,
            relation: export.relation
          )
        end

        def storage_client
          Import::Clients::ObjectStorage.new(
            provider: configuration.provider,
            bucket: configuration.bucket,
            credentials: configuration.object_storage_credentials
          )
        end

        def configuration
          export.offline_export.configuration
        end

        def validate_upload_url!(url)
          ::Gitlab::HTTP_V2::UrlBlocker.validate!(url, **Import::Framework::UrlBlockerParams.new.to_h)
        end
      end
    end
  end
end
