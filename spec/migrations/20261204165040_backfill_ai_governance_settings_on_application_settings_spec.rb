# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe BackfillAiGovernanceSettingsOnApplicationSettings, migration: :gitlab_main_cell_setting, feature_category: :ai_governance do
  let(:application_settings) { table(:application_settings) }

  let(:sub_settings) do
    %w[
      ai_governance_dap_dashboard_enabled
      ai_governance_external_agents_dashboard_enabled
      ai_governance_mcp_auditing_enabled
    ]
  end

  let(:all_settings) { ['ai_governance_enabled', *sub_settings] }

  describe '#up', :aggregate_failures do
    context 'when storage is true' do
      let!(:setting) { application_settings.create!(ai_audit_events_storage_enabled: true) }

      it 'turns on every AI Governance setting' do
        migrate!

        expect(setting.reload.attributes.slice(*all_settings).values).to all(be(true))
      end
    end

    context 'when only one setting differs' do
      let!(:settings_by_column) do
        {
          'ai_governance_enabled' => application_settings.create!(ai_audit_events_storage_enabled: true,
            **sub_settings.index_with(true))
        }.merge(
          sub_settings.index_with do |column|
            application_settings.create!(ai_audit_events_storage_enabled: true, **all_settings.index_with(true),
              column => false)
          end
        )
      end

      it 'updates that setting' do
        migrate!

        settings_by_column.each do |column, setting|
          expect(setting.reload[column]).to be(true)
        end
      end
    end

    context 'when storage is false' do
      let!(:setting) do
        application_settings.create!(ai_audit_events_storage_enabled: false, **all_settings.index_with(true))
      end

      it 'turns off the sub-settings and keeps ai_governance_enabled on' do
        migrate!

        setting.reload
        expect(setting.attributes.slice(*sub_settings).values).to all(be(false))
        expect(setting.ai_governance_enabled).to be(true)
      end
    end
  end
end
