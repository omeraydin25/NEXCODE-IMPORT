# frozen_string_literal: true

class AddDeliveryLoggingSettingsToWebHooks < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def up
    add_column :web_hooks, :log_successful_deliveries, :boolean, null: true, if_not_exists: true
    add_column :web_hooks, :log_failed_deliveries, :boolean, null: true, if_not_exists: true
  end

  def down
    remove_column :web_hooks, :log_failed_deliveries, if_exists: true
    remove_column :web_hooks, :log_successful_deliveries, if_exists: true
  end
end
