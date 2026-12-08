# frozen_string_literal: true

module Geo
  module Tools
    module Resolutions
      # SPIKE (gitlab-org/gitlab#602803): deletes uploads on the primary whose verification
      # failed with the catalog's orphaned-data pattern (the owning model is missing).
      # Primary-side and genuinely destructive: it removes Upload records, so it is gated
      # behind DRY_RUN=false and, for a real iteration, needs the data-deletion review. It
      # matches only the narrow catalog pattern, never a broad one.
      #
      # uploads is PARTITION BY LIST (model_type) with 20+ partitions, and id is not the
      # partition key, so batching the parent table by id fans out across every partition
      # and would time out as the table grows. Instead we iterate one scope per physical
      # partition (see #each_partition_scope), so every each_batch stays inside one partition.
      #
      # The verification-failure match is a substring (ILIKE) filter, so it is not
      # index-backed. Rather than filter then batch (which makes each_batch scan to the Nth
      # matching row), we walk each partition by its primary key and apply the filter inside
      # each batch, so the substring only runs over BATCH_SIZE rows at a time. See
      # doc/development/database/iterating_tables_in_batches.md#slow-iteration.
      class DeleteOrphanedUploads < Base
        def affected_count
          return 0 if pattern.blank?

          count = 0
          each_partition_scope do |scope|
            scope.each_batch(of: BATCH_SIZE) { |batch| count += matching(batch).count }
          end
          count
        end

        def sample(limit: 5)
          return [] if pattern.blank?

          samples = []
          each_partition_scope do |scope|
            scope.each_batch(of: BATCH_SIZE) do |batch|
              matching(batch).limit(limit - samples.size).each do |upload|
                samples << "Upload ##{upload.id} (#{upload.path})"
              end
              break if samples.size >= limit
            end
            break if samples.size >= limit
          end
          samples
        end

        def apply(limit: nil)
          return 0 if pattern.blank?

          deleted = 0
          remaining = limit

          each_partition_scope do |scope|
            break if remaining && remaining <= 0

            scope.each_batch(of: BATCH_SIZE) do |batch|
              ids = matching(batch).pluck(:id) # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- bounded by each_batch
              ids = ids.first(remaining) if remaining

              if ids.any?
                # delete_all, not destroy: these rows are orphaned (the owning model is gone),
                # so the after_destroy delete_file! callback would build an uploader from the
                # missing model and fail. We only remove the tracking rows; any leftover blob is
                # handled by separate uploads cleanup.
                Upload.where(id: ids).delete_all
                # Log the count and id range rather than the full id list: a real run can delete
                # up to BATCH_SIZE rows per batch, and dumping every id bloats the Geo log.
                log("Deleted orphaned uploads", count: ids.size, upload_id_range: ids.minmax)

                deleted += ids.size
                remaining -= ids.size if remaining
              end

              break if remaining && remaining <= 0
            end
          end

          deleted
        end

        def summary(count)
          "Deleted #{count} orphaned uploads."
        end

        private

        def pattern
          error_type.match_pattern
        end

        def matching(relation)
          relation.with_verification_failure_matching(pattern)
        end

        # The legacy path reads upload_states because nothing copies legacy failures into the
        # partition state tables. ai_vectorizable_file_uploads has no partition replicator, so
        # only the legacy path reads it, and nothing verifies it while the legacy replicator is off.
        def each_partition_scope(&)
          if ::Geo::UploadReplicator.verification_enabled?
            each_physical_partition(&)
          else
            Gitlab::Geo.upload_partition_replicator_classes.each do |replicator|
              yield replicator.model.all
            end
          end
        end

        def each_physical_partition
          Gitlab::Database::SharedModel.using_connection(Upload.connection) do
            Gitlab::Database::PostgresPartitionedTable.each_partition(Upload.table_name) do |partition|
              yield Upload.from("#{partition.identifier} AS #{Upload.table_name}")
            end
          end
        end
      end
    end
  end
end
