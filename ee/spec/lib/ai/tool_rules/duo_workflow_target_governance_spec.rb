# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ToolRules::DuoWorkflowTargetGovernance, feature_category: :duo_agent_platform do
  let_it_be(:group) { create(:group) }

  before do
    create(:ai_tool_rule, namespace: group, tool_name: 'create_work_item', web_access: :deny)
  end

  it 'resolves the rules with the MCP server governance flag off' do
    stub_feature_flags(duo_mcp_server_governance_rule_enforcement: false)

    expect(described_class.new([group], surface: :web).permission_for('create_work_item')).to eq('deny')
  end
end
