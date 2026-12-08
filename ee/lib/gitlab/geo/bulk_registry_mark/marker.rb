# frozen_string_literal: true

module Gitlab
  module Geo
    module BulkRegistryMark
      # Compares one data type's registries on this secondary with a bucket listing and the
      # primary's verification state, and marks the rows that match as synced and verified.
      #
      # A row is marked only when all of these hold:
      # - the registry row is pending and brand new (`brand_new_pending`)
      # - the model record was created before the cutoff, so a record created on the other site
      #   after the failover started, which may reuse an id, is left to the normal sync
      # - the file is in object storage and its key is in the listing
      # - the primary verified the record, and its checksum equals the listed size
      # - for job artifacts, the size column equals the listed size
      #
      # The registries are in the Geo tracking database and the primary state is in the main or
      # CI database, so one UPDATE cannot check both. The UPDATE carries the primary checksum it
      # compared and rechecks the registry side (pending and brand new). After the UPDATE the
      # primary state is read again, and any written row whose primary state changed in between
      # is put back to pending with `resync`, so the normal sync handles it.
      # rubocop: disable CodeReuse/ActiveRecord -- a bulk tool across the registry, model and state tables of
      # several data types; the queries only make sense together, so they stay in this class
      class Marker
        COUNTERS = %i[
          planned_ids not_replicable no_registry_row not_eligible
          candidate_rows not_found_or_after_cutoff not_in_object_storage no_blob_path not_listed
          size_differs primary_not_verified checksum_differs matched updated reset_after_recheck
        ].freeze

        Error = Class.new(StandardError)

        attr_reader :counters

        # @param [String] data_type a key of BulkRegistryMark::DATA_TYPES
        # @param [Time] cutoff only records created before this time are marked
        # @param [Boolean] write update the matched rows; read only when false
        # @param [Boolean] match_all_rows read only: evaluate every row, not only brand new ones
        def initialize(data_type:, cutoff:, write: false, match_all_rows: false)
          if write && match_all_rows
            raise ArgumentError, 'match_all_rows is read-only and cannot be combined with write'
          end

          definition = BulkRegistryMark::DATA_TYPES.fetch(data_type)
          @replicator_class = definition[:replicator].constantize
          @size_column = definition[:size_column]
          @cutoff = cutoff
          @write = write
          @match_all_rows = match_all_rows
          @counters = COUNTERS.index_with(0)
        end

        # @param [Array<Integer>] model_ids model record ids to evaluate
        # @param [Hash{String => Integer}] listing object key => size, from BucketLister#list
        # @note `updated` counts every row the UPDATE wrote, including the rows later put back by
        #   `reset_after_recheck`.
        # @return [Hash] the counters, summed over every call
        # @raise [Error] when a row whose primary state changed could not be reset
        def mark(model_ids, listing)
          candidates = candidate_registry_ids(model_ids)
          count_planned(model_ids, candidates)
          counters[:candidate_rows] += candidates.size
          return counters if candidates.empty?

          matches = matching_rows(candidates, listing)
          counters[:matched] += matches.size

          write_matches(matches) if write && matches.any?

          counters
        end

        private

        attr_reader :replicator_class, :size_column, :cutoff, :write, :match_all_rows

        def registry_class
          replicator_class.registry_class
        end

        def model
          replicator_class.model
        end

        def foreign_key
          registry_class.model_foreign_key
        end

        def eligible_registries
          registry_class.pending.brand_new_pending
        end

        # @note A planned id that is not a candidate has a row Geo already synced, failed or started, has no
        #   registry row yet because the consistency worker has not created it, or is a record Geo does not
        #   replicate to this site.
        def count_planned(model_ids, candidates)
          counters[:planned_ids] += model_ids.size
          missing = model_ids - candidates.keys
          return if missing.empty?

          with_row = match_all_rows ? [] : registry_class.where(foreign_key => missing).pluck(foreign_key)
          counters[:not_eligible] += with_row.size

          without_row = missing - with_row
          return if without_row.empty?

          # Records Geo does not replicate to this site never get a registry, for example merge request diffs
          # stored in the database or cleaned by DeleteDiffFilesWorker, so a rerun would not change them
          replicable = model.replicables_for_current_secondary(without_row).pluck(model.primary_key).size
          counters[:no_registry_row] += replicable
          counters[:not_replicable] += without_row.size - replicable
        end

        # @return [Hash{Integer => Integer}] model id => registry id
        def candidate_registry_ids(model_ids)
          scope = match_all_rows ? registry_class.all : eligible_registries
          scope.where(foreign_key => model_ids).pluck(foreign_key, :id).to_h
        end

        # @note The scope Geo uses for records that belong on this secondary (available replicables, object storage
        #   and selective sync). None of the DATA_TYPES replicators needs blob_location_preloads.
        # @param [Array<Integer>] model_ids not empty: the scopes drop the id filter for an empty list
        def replicable_records(model_ids)
          model.replicables_for_current_secondary(model_ids)
        end

        # @return [Array<Hash>] { registry_id:, model_id:, checksum:, blob_path:, uploader_class: }
        def matching_rows(candidates, listing)
          records = replicable_records(candidates.keys).where(model.arel_table[:created_at].lt(cutoff))
          primary = primary_states(candidates.keys)
          found = 0

          matches = records.filter_map do |record|
            found += 1
            match_row(record, candidates.fetch(record.id), listing, primary[record.id])
          end

          counters[:not_found_or_after_cutoff] += candidates.size - found
          matches
        end

        def match_row(record, registry_id, listing, primary)
          replicator = replicator_class.new(model_record: record)
          return count(:not_in_object_storage) if replicator.carrierwave_uploader.file_storage?

          location = replicator.registry_blob_location
          return count(:no_blob_path) unless location[:blob_path]

          size = listing[location[:blob_path]]
          return count(:not_listed) if size.nil?
          return count(:size_differs) if size_column && record[size_column] != size
          return count(:primary_not_verified) unless primary&.fetch(:verified)

          # The checksum the primary records for a file in object storage: its size, as Geo
          # formats it (EE::GeoHelper#format_file_size_for_checksum)
          checksum = replicator.format_file_size_for_checksum(size.to_s)
          return count(:checksum_differs) unless primary[:checksum] == checksum.b

          location.merge(registry_id: registry_id, model_id: record.id, checksum: checksum)
        end

        # @return [Hash{Integer => Hash}] model id => { verified:, checksum: }
        def primary_states(model_ids)
          state_class = model.verification_state_table_class
          key = model.verification_state_model_key
          succeeded = model.verification_state_value(:verification_succeeded)

          # The state tables have no sha_attribute: the primary stores the checksum string itself
          # ("0175" as the bytes 30 31 37 35), not the bytes it encodes as hex, as the registries do
          state_class.where(key => model_ids)
            .pluck(key, :verification_state, :verification_checksum)
            .to_h { |id, state, checksum| [id, { verified: state == succeeded, checksum: checksum&.b }] }
        end

        def write_matches(matches)
          written = update_rows(matches)
          counters[:updated] += written.size

          reset_changed_rows(matches.select { |match| written.include?(match[:registry_id]) })
        end

        # @return [Set<Integer>] ids of the registry rows the UPDATE changed
        def update_rows(matches)
          connection = registry_class.connection
          table = registry_class.quoted_table_name
          # Only upload registries have uploader_class, and DATA_TYPES has none
          location_columns = %w[blob_path]

          values = matches.map do |match|
            row = [Integer(match[:registry_id]), connection.quote(match[:checksum])] +
              location_columns.map { |column| connection.quote(match[column.to_sym]) }
            "(#{row.join(', ')})"
          end

          constant = registry_class.synced_and_verified_attributes(verification_checksum: nil, time: Time.current)
            .except(:verification_checksum)
          assignments = [
            registry_class.sanitize_sql_for_assignment(constant),
            "verification_checksum = decode(matches.checksum, 'hex')",
            *location_columns.map { |column| "#{column} = matches.#{column}" }
          ].join(', ')

          # FOR UPDATE makes PostgreSQL check the conditions again on a row another transaction changed in the
          # meantime, for example a sync worker that started the download, so such a row is left out
          eligible = eligible_registries.where(id: matches.pluck(:registry_id)).select(:id).lock

          result = connection.exec_query(<<~SQL, "#{registry_class.name} bulk mark synced and verified")
            UPDATE #{table}
            SET #{assignments}
            FROM (VALUES #{values.join(', ')}) AS matches(id, checksum, #{location_columns.join(', ')})
            WHERE #{table}.id = matches.id AND #{table}.id IN (#{eligible.to_sql})
            RETURNING #{table}.id
          SQL

          result.rows.to_set(&:first)
        end

        # @note The primary may have changed a record between the first read and the UPDATE, so this
        #   reads the primary state again and sends the rows that no longer match back to the sync.
        # @param [Array<Hash>] written the matches the UPDATE changed
        def reset_changed_rows(written)
          primary = primary_states(written.pluck(:model_id))
          changed = written.reject do |match|
            state = primary[match[:model_id]]
            state && state[:verified] && state[:checksum] == match[:checksum]
          end
          return if changed.empty?

          failed = registry_class.id_in(changed.pluck(:registry_id)).reject(&:resync)
          counters[:reset_after_recheck] += changed.size - failed.size
          return if failed.empty?

          raise Error, "Could not reset registries #{failed.map(&:id).join(', ')} after their primary state changed; " \
            'resync them before trusting this run'
        end

        def count(counter)
          counters[counter] += 1
          nil
        end
      end
      # rubocop: enable CodeReuse/ActiveRecord
    end
  end
end
