# frozen_string_literal: true

class RemoveEarlyAccessStudioParticipantFromUserPreferences < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def up
    remove_column :user_preferences, :early_access_studio_participant
  end

  def down
    add_column :user_preferences, :early_access_studio_participant, :boolean, default: false, null: false
  end
end
