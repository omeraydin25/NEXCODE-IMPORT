# frozen_string_literal: true

module Cells
  # A rotation of the keys of a key family, identified by a value derived from its keys, such as
  # {Gitlab::BackgroundOperation::ReencryptDbKeyBase.current_rotation_id}. It's first seen when it's created.
  class EncryptionKeyRotation < ApplicationRecord
    self.table_name = 'encryption_key_rotations'

    enum :key_family, { db_key_base: 0 }

    has_many :tables, class_name: 'Cells::EncryptionKeyRotationTable', inverse_of: :rotation

    validates :key_family, :rotation_id, presence: true
    validates :rotation_id, length: { maximum: 64 }

    # @param key_family [Symbol, String] a key of {key_families}
    # @param rotation_id [String]
    # @return [EncryptionKeyRotation] the rotation, created when it's new
    # @raise [ActiveRecord::RecordInvalid] when a new rotation is invalid
    # @note Not `find_or_create_by!`, which fails when concurrent jobs insert the same row, nor
    #   `create_or_find_by!`, which needs a subtransaction
    def self.find_or_create!(key_family:, rotation_id:)
      # Skips the insert when the row exists, as it does on nearly every call
      find_rotation(key_family: key_family, rotation_id: rotation_id) || begin
        # insert_all skips validations
        new(key_family: key_family, rotation_id: rotation_id).validate!
        # created_at is when the rotation was first seen, so it comes from the application clock
        now = Time.current
        insert_all(
          [{ key_family: key_families.fetch(key_family.to_s), rotation_id: rotation_id, created_at: now,
             updated_at: now }],
          unique_by: [:key_family, :rotation_id]
        )

        # ON CONFLICT DO NOTHING returns no row when it already existed
        find_by!(key_family: key_family, rotation_id: rotation_id)
      end
    end

    # @param key_family [Symbol, String] a key of {key_families}
    # @param rotation_id [String]
    # @return [EncryptionKeyRotation, nil]
    def self.find_rotation(key_family:, rotation_id:)
      find_by(key_family: key_family, rotation_id: rotation_id)
    end

    # @return [Boolean] whether this call completed the rotation, false when it already was
    # @note A single statement, so that the time of the first completion is kept
    def complete!
      now = Time.current
      completed = self.class.where(id: id, completed_at: nil).update_all(completed_at: now, updated_at: now) > 0
      reset

      completed
    end
  end
end
