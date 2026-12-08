# frozen_string_literal: true

# Seeds encryption_key_rotations and encryption_key_rotation_tables so migrations touching them are exercised by
# db:migrate:multi-version-upgrade. Covers a completed and an ongoing rotation, and tables mid-pass and finished.
class Gitlab::Seeder::EncryptionKeyRotations # rubocop:disable Style/ClassAndModuleChildren -- seeder convention
  def seed!
    completed = Gitlab::Encryption::DbKeyBaseRotation::RotationState.new(format('%016x', 1))
    completed.record_finished_pass!('users', 1)
    completed.found_rows!('users', 1)
    completed.finish_table!('users', :done)
    completed.complete!

    ongoing = Gitlab::Encryption::DbKeyBaseRotation::RotationState.new(format('%016x', 2))
    ongoing.record_finished_pass!('users', 0)
    ongoing.found_rows!('ci_variables', 1)
  end
end

Gitlab::Seeder.quiet do
  Gitlab::Seeder::EncryptionKeyRotations.new.seed!
end
