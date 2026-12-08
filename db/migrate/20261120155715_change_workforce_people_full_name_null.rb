# frozen_string_literal: true

class ChangeWorkforcePeopleFullNameNull < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    change_column_null :workforce_people, :full_name, true
  end
end
