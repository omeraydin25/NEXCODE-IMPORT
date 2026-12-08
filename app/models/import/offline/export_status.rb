# frozen_string_literal: true

module Import
  module Offline
    class ExportStatus < ::Import::ExportStatus
      OFFLINE_CACHE_KEY = 'offline_import/export_status/%{entity_id}/%{relation}'
      RELATION_METADATA_MAX_SIZE = 10.kilobytes

      RelationMetadataTooLargeError = Class.new(StandardError)

      def initialize(pipeline_tracker, relation)
        super

        @configuration = @entity.bulk_import.offline_configuration

        @client = ::Import::Clients::ObjectStorage.new(
          provider: @configuration.provider,
          bucket: @configuration.bucket,
          credentials: @configuration.object_storage_credentials
        )
      end

      def in_progress?
        false
      end

      def failed?
        status['error'].present?
      end

      # In offline transfer, relation exports are never pending. All export files must have already completed
      # and been uploaded to the configured bucket. Missing files are considered failed.
      def waiting_on_export?
        false
      end

      def error
        status['error']
      end

      def batched?
        !!status['batched']
      end

      def batches_count
        return 0 unless batched?

        status['batch_numbers'].length
      end

      def all_batch_numbers
        status['batch_numbers'].map(&:to_i).sort
      end

      def batch_failed?(batch_number)
        raise ArgumentError, "Batch number (#{batch_number}) must be >= 1" if batch_number < 1

        return unless batched?

        status['batch_numbers'].map(&:to_i).exclude?(batch_number)
      end

      def batch_error(batch_number)
        return unless batch_failed?(batch_number)

        format(
          s_('OfflineTransfer|Export relation batch file not found for relation: %{relation}, batch: %{batch_number}'),
          relation: relation, batch_number: batch_number
        )
      end

      def total_objects_count
        # Only file extraction pipelines have relation export files in the bucket.
        return 0 unless pipeline_tracker.file_extraction_pipeline?

        status['total_objects_count'].to_i
      end

      private

      attr_reader :client, :configuration

      def status
        cached_status = status_from_cache
        return cached_status if cached_status

        status_from_bucket
      end
      strong_memoize_attr :status

      def status_from_bucket
        status = {}

        if batch_numbers.present?
          log_missing_batches

          status['batched'] = true
          status['batch_numbers'] = batch_numbers
        elsif unbatched_relation_key_present?
          status['batched'] = false
          status['batch_numbers'] = []
        elsif empty_relation_export?
          # A batched relation with no objects uploads no export files, so the pipeline finishes without batches.
          status['batched'] = true
          status['batch_numbers'] = []
        else
          status['error'] = format(
            s_('OfflineTransfer|Export files not found for relation: %{relation}'),
            relation: relation
          )
        end

        status['total_objects_count'] = relation_metadata ? relation_metadata['total_objects_count'] : 0

        Gitlab::Json.safe_parse(cache_status(status))
      end

      def empty_relation_export?
        return false unless relation_metadata

        relation_metadata['status'] == ObjectKeyBuilder::RELATION_METADATA_FINISHED_STATUS &&
          relation_metadata['total_objects_count'] == 0
      end

      # Returns nil when the file is missing or malformed. Exports made before the metadata file
      # existed have none, so nil means unknown rather than failed.
      def relation_metadata
        object_key = object_key_builder.download_relation_metadata_object_key(
          relation: relation, entity_source_full_path: entity.source_full_path
        )

        validate_request_url!(object_key)

        body = +''
        client.stream(object_key) do |chunk, _remaining, _total|
          body << chunk

          raise RelationMetadataTooLargeError if body.bytesize > RELATION_METADATA_MAX_SIZE
        end

        parse_relation_metadata(body)
      rescue ::Import::Clients::ObjectStorage::NotFoundError, RelationMetadataTooLargeError
        nil
      end
      strong_memoize_attr :relation_metadata

      def parse_relation_metadata(body)
        metadata = Gitlab::Json::SafeParser.parse(body)
        return unless metadata.is_a?(Hash)

        # The count is untrusted and ends up in a bigint column, so bound it.
        count = metadata['total_objects_count']
        return unless count.is_a?(Integer) && count.between?(0, Gitlab::Database::MAX_BIGINT_VALUE)

        metadata.slice('status', 'total_objects_count')
      rescue JSON::ParserError
        nil
      end

      def batch_keys
        entity_prefix = configuration.entity_prefix_for_path(entity.source_full_path)
        batch_prefix = object_key_builder.batched_object_key_prefix(
          relation: relation, entity_prefix: entity_prefix
        )

        validate_request_url!(batch_prefix)

        client.object_keys_for_prefix(batch_prefix)
      end
      strong_memoize_attr :batch_keys

      def batch_numbers
        batch_keys.filter_map do |key|
          batch_number = object_key_builder.batch_number(key)
          next batch_number if batch_number
        end
      end
      strong_memoize_attr :batch_numbers

      def log_missing_batches
        missing_batches_count = batch_numbers.max - batch_numbers.uniq.size
        return unless missing_batches_count > 0

        ::BulkImports::Logger.build.with_tracker(pipeline_tracker).warn(
          message: 'Potentially missing relation batch files',
          relation: relation,
          missing_batches_count: missing_batches_count
        )
      end

      def unbatched_relation_key_present?
        batch_keys.any? { |key| object_key_builder.unbatched_relation_key?(key, relation) }
      end

      def validate_request_url!(prefix)
        url = client.request_url(prefix)
        ::Gitlab::HTTP_V2::UrlBlocker.validate!(url, **Import::Framework::UrlBlockerParams.new.to_h)
      end

      def object_key_builder
        Import::Offline::ObjectKeyBuilder.new(configuration)
      end
      strong_memoize_attr :object_key_builder

      def cache_key(cache_key_template = OFFLINE_CACHE_KEY)
        super
      end
    end
  end
end
