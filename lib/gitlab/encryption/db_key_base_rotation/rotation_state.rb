# frozen_string_literal: true

module Gitlab
  module Encryption
    module DbKeyBaseRotation
      # The progress of a key rotation: when it was first seen, each table's verification passes, and whether it's
      # complete. Kept in {Cells::EncryptionKeyRotation} and {Cells::EncryptionKeyRotationTable}, since background
      # operations and their jobs are detached about 2 weeks after they finish.
      #
      # @note Reads use the primary: a job records its rows on the main database while its operation may be on
      #   another one, so a replica could still miss them when the operation is seen finished. Writes open no
      #   transaction, so call them outside any transaction of another database.
      class RotationState
        include Gitlab::Utils::StrongMemoize

        # @param rotation_id [String] {Gitlab::BackgroundOperation::ReencryptDbKeyBase.current_rotation_id}
        # @param key_family [Symbol] a key of {Cells::EncryptionKeyRotation.key_families}
        # @raise [ArgumentError] when the key family is unknown
        def initialize(rotation_id, key_family: :db_key_base)
          unless ::Cells::EncryptionKeyRotation.key_families.key?(key_family.to_s)
            raise ArgumentError, "Unknown key family: #{key_family}"
          end

          @rotation_id = rotation_id
          @key_family = key_family
        end

        attr_reader :rotation_id, :key_family

        # @return [ActiveSupport::TimeWithZone] when the rotation was first seen, which is now on the first call
        def record_first_seen!
          rotation.created_at
        end

        # @return [ActiveSupport::TimeWithZone, nil] when the rotation was first seen, or nil before it was
        def first_seen_at
          find_rotation&.created_at
        end

        # @return [Boolean]
        def completed?
          find_rotation&.completed_at.present?
        end

        # @return [Boolean] whether this call completed the rotation, false when it already was
        def complete!
          rotation.complete!
        end

        # @param table_name [String]
        # @return [Symbol, Integer, nil] `:done` or `:exhausted`, else the number of the table's last finished
        #   pass, or nil before its first pass finished
        def table_status(table_name)
          table = find_table(table_name)
          return if table.nil?

          table.status&.to_sym || table.last_finished_pass
        end

        # @param table_name [String]
        # @param pass_number [Integer]
        # @return [void]
        # @raise [ArgumentError] when the pass number isn't an Integer
        def record_finished_pass!(table_name, pass_number)
          raise ArgumentError, "Not a pass number: #{pass_number.inspect}" unless pass_number.is_a?(Integer)

          table(table_name).record_finished_pass!(pass_number)
        end

        # @param table_name [String]
        # @param status [Symbol] a key of {Cells::EncryptionKeyRotationTable.statuses}
        # @return [void]
        # @raise [ArgumentError] when the status is unknown
        def finish_table!(table_name, status)
          unless ::Cells::EncryptionKeyRotationTable.statuses.key?(status.to_s)
            raise ArgumentError, "Unknown status: #{status.inspect}"
          end

          table(table_name).finish!(status)
        end

        # @param table_name [String]
        # @param pass_number [Integer]
        # @return [void]
        # @raise [ArgumentError] when the pass number isn't an Integer
        # @note A pass found rows when it re-encrypted a row or left one behind, so it can't be the last
        def found_rows!(table_name, pass_number)
          raise ArgumentError, "Not a pass number: #{pass_number.inspect}" unless pass_number.is_a?(Integer)

          table(table_name).add_pass_with_rows!(pass_number)
        end

        # @param table_name [String]
        # @param pass_number [Integer]
        # @return [Boolean]
        def found_rows?(table_name, pass_number)
          table = find_table(table_name)
          table.present? && table.passes_with_rows.include?(pass_number)
        end

        private

        # @return [Cells::EncryptionKeyRotation] the rotation, which is created when it's new
        def rotation
          ::Cells::EncryptionKeyRotation.find_or_create!(key_family: key_family, rotation_id: rotation_id)
        end
        strong_memoize_attr :rotation

        # @param table_name [String]
        # @return [Cells::EncryptionKeyRotationTable] the table, which is created when it's new
        def table(table_name)
          ::Cells::EncryptionKeyRotationTable.find_or_create!(rotation: rotation, table_name: table_name)
        end

        # @return [Cells::EncryptionKeyRotation, nil] the rotation, read from the primary without creating it
        def find_rotation
          use_primary do
            ::Cells::EncryptionKeyRotation.find_rotation(key_family: key_family, rotation_id: rotation_id)
          end
        end

        # @param table_name [String]
        # @return [Cells::EncryptionKeyRotationTable, nil] the table, read from the primary without creating its
        #   rotation
        def find_table(table_name)
          use_primary do
            found = found_rotation
            ::Cells::EncryptionKeyRotationTable.find_table(rotation: found, table_name: table_name) if found
          end
        end

        # @return [Cells::EncryptionKeyRotation, nil] the rotation, read from the primary without creating it
        # @note Memoized once found, since its id doesn't change. A miss isn't, so a later read sees a new rotation.
        def found_rotation
          @found_rotation ||= find_rotation
        end

        def use_primary(&)
          load_balancer = ::Cells::EncryptionKeyRotation.load_balancer
          ::Gitlab::Database::LoadBalancing::SessionMap.current(load_balancer).use_primary(&)
        end
      end
    end
  end
end
