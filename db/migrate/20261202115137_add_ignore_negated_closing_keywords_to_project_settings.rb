# frozen_string_literal: true

class AddIgnoreNegatedClosingKeywordsToProjectSettings < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :project_settings, :ignore_negated_closing_keywords, :boolean, default: false, null: false
  end
end
