# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::SubSettings, feature_category: :ai_governance do
  it 'derives a lock for each setting' do
    expect(described_class::LOCKS).to eq(described_class::SETTINGS.map { |setting| :"lock_#{setting}" })
  end

  it 'lists each setting followed by its lock' do
    expect(described_class::SETTINGS_WITH_LOCKS).to eq(%i[
      ai_governance_dap_dashboard_enabled lock_ai_governance_dap_dashboard_enabled
      ai_governance_external_agents_dashboard_enabled lock_ai_governance_external_agents_dashboard_enabled
      ai_governance_mcp_auditing_enabled lock_ai_governance_mcp_auditing_enabled
    ])
  end

  it 'only lists columns that exist on every settings table', :aggregate_failures do
    expect(ProjectSetting.column_names).to include(*described_class::SETTINGS.map(&:to_s))
    expect(NamespaceSetting.column_names).to include(*described_class::SETTINGS_WITH_LOCKS.map(&:to_s))
    expect(ApplicationSetting.column_names).to include(*described_class::SETTINGS_WITH_LOCKS.map(&:to_s))
  end
end
