# frozen_string_literal: true

module Cells
  # The progress of a table in an {EncryptionKeyRotation}: its last finished pass, its final status, and the passes that
  # found rows.
  class EncryptionKeyRotationTable < ApplicationRecord
    self.table_name = 'encryption_key_rotation_tables'

    enum :status, { done: 1, exhausted: 2 }

    belongs_to :rotation, class_name: 'Cells::EncryptionKeyRotation', inverse_of: :tables,
      foreign_key: :encryption_key_rotation_id

    validates :table_name, presence: true, length: { maximum: 63 }

    # @param rotation [EncryptionKeyRotation]
    # @param table_name [String]
    # @return [EncryptionKeyRotationTable] the table, created when it's new
    # @raise [ActiveRecord::RecordInvalid] when a new table is invalid
    # @note Not `find_or_create_by!`, which fails when concurrent jobs insert the same row, nor
    #   `create_or_find_by!`, which needs a subtransaction
    def self.find_or_create!(rotation:, table_name:)
      # Skips the insert when the row exists, as it does on nearly every call
      find_table(rotation: rotation, table_name: table_name) || begin
        # insert_all skips validations
        new(rotation: rotation, table_name: table_name).validate!
        insert_all([{ encryption_key_rotation_id: rotation.id, table_name: table_name }],
          unique_by: [:encryption_key_rotation_id, :table_name])

        # ON CONFLICT DO NOTHING returns no row when it already existed
        find_by!(rotation: rotation, table_name: table_name)
      end
    end

    # @param rotation [EncryptionKeyRotation]
    # @param table_name [String]
    # @return [EncryptionKeyRotationTable, nil]
    def self.find_table(rotation:, table_name:)
      find_by(rotation: rotation, table_name: table_name)
    end

    # @param pass_number [Integer] the number of the pass that finished
    # @return [void]
    # @note A single statement, so that a stale caller can't move the table back to an earlier pass
    def record_finished_pass!(pass_number)
      self.class.where(id: id)
        .update_all(['last_finished_pass = GREATEST(last_finished_pass, ?::smallint), updated_at = ?',
          pass_number, Time.current])

      nil
    end

    # @param status [Symbol, String] a key of {statuses}
    # @return [void]
    # @raise [ArgumentError] when the status is unknown
    # @note A single statement, so that the first final status wins. Finished passes don't clear it either.
    def finish!(status)
      value = self.class.statuses.fetch(status.to_s) { raise ArgumentError, "Unknown status: #{status.inspect}" }
      self.class.where(id: id, status: nil).update_all(status: value, updated_at: Time.current)

      nil
    end

    # @param pass_number [Integer] the number of the pass that found rows
    # @return [void]
    # @note A single statement, so that concurrent jobs of the pass don't overwrite each other's passes. It
    #   doesn't refresh the record's `passes_with_rows`.
    def add_pass_with_rows!(pass_number)
      self.class.where(id: id).where.not('? = ANY(passes_with_rows)', pass_number)
        .update_all(['passes_with_rows = array_append(passes_with_rows, ?::smallint), updated_at = ?',
          pass_number, Time.current])

      nil
    end
  end
end
