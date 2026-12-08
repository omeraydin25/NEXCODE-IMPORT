# frozen_string_literal: true

class ChangeApplicationSettingsDuoAutoModeEnabledDefault < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    change_column_default :application_settings, :duo_auto_mode_enabled, from: false, to: true
  end
end
