# frozen_string_literal: true

class AddMarkdownShiftEnterLineBreakToUserPreferences < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :user_preferences, :markdown_shift_enter_line_break, :boolean, default: false, null: false
  end
end
