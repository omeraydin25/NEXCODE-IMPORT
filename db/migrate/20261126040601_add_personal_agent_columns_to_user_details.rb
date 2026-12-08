# frozen_string_literal: true

class AddPersonalAgentColumnsToUserDetails < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :user_details, :provisioned_by_user_id, :bigint
    add_column :user_details, :deactivated_with_owner, :boolean, default: false, null: false
  end
end
