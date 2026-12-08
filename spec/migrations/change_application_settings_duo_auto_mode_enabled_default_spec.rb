# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe ChangeApplicationSettingsDuoAutoModeEnabledDefault, feature_category: :duo_agent_platform do
  let(:application_settings) { table(:application_settings) }

  it 'changes the duo_auto_mode_enabled default to true' do
    reversible_migration do |migration|
      migration.before -> {
        application_settings.reset_column_information

        expect(application_settings.column_defaults['duo_auto_mode_enabled']).to be false
      }

      migration.after -> {
        application_settings.reset_column_information

        expect(application_settings.column_defaults['duo_auto_mode_enabled']).to be true
      }
    end
  end
end
