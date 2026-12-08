# frozen_string_literal: true

module VirtualRegistries
  module Packages
    module Maven
      module Cache
        module Entries
          class CreateOrUpdateService < BaseCreateOrUpdateCacheEntriesService
            extend ::Gitlab::Utils::Override
            include ::Gitlab::ExclusiveLeaseHelpers

            # Rack::Timeout ends the request after 60 seconds by default, well inside the lease.
            LEASE_TTL = 2.minutes

            ENTRY_REMOVED_ERROR = ServiceResponse.error(
              message: 'Cache entry was removed during the refetch', reason: :cache_entry_removed
            ).freeze

            override :entry_class
            def entry_class
              ::VirtualRegistries::Packages::Maven::Cache::Remote::Entry
            end

            private

            override :existing_entry_response
            def existing_entry_response
              return unless temp_upload?

              in_lock(lease_key, ttl: LEASE_TTL, retries: 0) do
                # Look up under the lease: the entry can be removed while Workhorse streams the upload.
                existing_entry = upstream.default_cache_entries.find_by_relative_path(relative_path)
                next ENTRY_REMOVED_ERROR unless existing_entry

                refetch(existing_entry)
              end
            rescue FailedToObtainLockError
              # Another refetch of the same file holds the lease and writes the same bytes.
              Gitlab::AppJsonLogger.info(
                message: 'Skipped concurrent Maven virtual registry cache entry refetch',
                group_id: upstream.group_id,
                upstream_id: upstream.id
              )
              ServiceResponse.success
            end

            # @note A refetch gets a temp upload. A first fetch gets a final-path upload, which has a pending
            #   direct upload.
            def temp_upload?
              return false unless file.remote_id.present?

              !::ObjectStorage::PendingDirectUpload.exists?( # rubocop:disable CodeReuse/ActiveRecord -- Redis lookup, not ActiveRecord
                ::VirtualRegistries::Cache::EntryUploader.storage_location_identifier,
                file.remote_id
              )
            end

            # @note Validate the new row before the copy, and save it right after, so no transaction is open
            #   during the copy.
            def refetch(existing_entry)
              copy_needed = !same_remote_bytes?(existing_entry)
              # An entry in local storage moves to object storage, where the copy put the new bytes.
              existing_entry.assign_attributes(
                entry_updates.except(:file).merge(file_store: ::ObjectStorage::Store::REMOTE)
              )
              existing_entry.validate!

              copy_upload_to(existing_entry) if copy_needed
              save_after_copy(existing_entry, copied: copy_needed)
              existing_entry.bump_downloads_count

              ServiceResponse.success(payload: { cache_entry: existing_entry })
            end

            # @note The object now holds the new bytes. If the row can't match them, take the entry out of
            #   the cache, so the next pull refetches instead of serving new bytes with old checksums.
            def save_after_copy(existing_entry, copied:)
              # refetch already validated, and the uniqueness checks scan every partition.
              existing_entry.save!(validate: false)
            rescue StandardError
              existing_entry.update_column(:status, :pending_destruction) if copied
              raise
            end

            # @note The client waits for this request, so don't copy bytes the entry already serves.
            def same_remote_bytes?(existing_entry)
              existing_entry.file_store == ::ObjectStorage::Store::REMOTE &&
                existing_entry.file_sha1 == file.sha1 &&
                existing_entry.size == file.size
            end

            def copy_upload_to(existing_entry)
              # The entry's object storage key, even for an entry in local storage.
              target_path = ::VirtualRegistries::Cache::EntryUploader.with_bucket_prefix(existing_entry.object_storage_key)
              # A separate uploader, so the entry's mounted uploader never points at the upload.
              uploader = ::VirtualRegistries::Cache::EntryUploader.new(existing_entry, :file)
              uploader.cache!(file)
              start = ::Gitlab::Metrics::System.monotonic_time
              uploader.file.copy_to(target_path)

              Gitlab::AppJsonLogger.info(
                message: 'Copied refetched Maven virtual registry cache entry',
                group_id: existing_entry.group_id,
                upstream_id: upstream.id,
                size: file.size,
                duration_s: (::Gitlab::Metrics::System.monotonic_time - start).round(3)
              )
            end

            def lease_key
              "virtual_registries:packages:maven:cache_entry:#{upstream.id}:#{Digest::SHA256.hexdigest(relative_path)}"
            end

            override :customize_updates
            def customize_updates(updates)
              # Missing ETags are kept out of updates, but a replacement file must clear a stale date.
              updates[:upstream_last_modified_at] = upstream_last_modified_at
            end

            def upstream_last_modified_at
              return if params[:last_modified].blank?

              Time.httpdate(params[:last_modified])
            rescue ArgumentError
              nil
            end
          end
        end
      end
    end
  end
end
