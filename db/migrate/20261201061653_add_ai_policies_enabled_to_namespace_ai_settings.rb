# frozen_string_literal: true

class AddAiPoliciesEnabledToNamespaceAiSettings < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :namespace_ai_settings, :ai_policies_enabled, :boolean, default: false, null: false
  end
end
