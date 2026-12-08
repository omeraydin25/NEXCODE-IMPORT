# frozen_string_literal: true

class AddUuidToApplicationSettingTerms < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :application_setting_terms, :uuid, :uuid, default: -> { 'gen_random_uuid_v7()' }
  end
end
