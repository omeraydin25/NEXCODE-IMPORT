# frozen_string_literal: true

class AddIncludeAgentContributionsToUserPreferences < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :user_preferences, :include_agent_contributions, :boolean, default: false, null: false
  end
end
