# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::ToolCallNames, feature_category: :compliance_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: create(:group, parent: group)) }

  let(:mcp_tools) do
    Ai::ToolRules::GovernedMcpTools.new(
      'get_repository_file' => { identities: ['get_repository_file'], action_type: :read },
      # The MCP annotation differs from the governing rule on purpose: the rule wins.
      'list_merge_requests' => { identities: ['gitlab_merge_request_search'], action_type: :write },
      'save_work_item' => { identities: %w[create_work_item update_work_item], action_type: :write }
    )
  end

  subject(:names) { described_class.new(project) }

  before do
    allow(Ai::ToolRules::GovernedMcpTools).to receive(:for).with(group).and_return(mcp_tools)
  end

  it 'names a built-in tool by its rule, as the Tool management tab does' do
    expect(names.resolve('create_issue')).to eq(tool_name: 'create_issue', governed: true, action_type: :write)
  end

  it 'names a GitLab MCP spelling by the rule that governs it' do
    expect(names.resolve('gitlab_get_repository_file'))
      .to eq(tool_name: 'get_repository_file', governed: true, action_type: :read)
  end

  it 'takes the action type from the governing rule for an aliased MCP tool' do
    expect(names.resolve('gitlab_list_merge_requests'))
      .to eq(tool_name: 'gitlab_merge_request_search', governed: true, action_type: :read)
  end

  it 'keeps the recorded name and the declared action type for a tool several rules govern' do
    expect(names.resolve('gitlab_save_work_item'))
      .to eq(tool_name: 'gitlab_save_work_item', governed: false, action_type: :write)
  end

  it 'keeps the recorded name with no action type when nothing governs it' do
    expect(names.resolve('orbit_invoke_command'))
      .to eq(tool_name: 'orbit_invoke_command', governed: false, action_type: nil)
  end

  describe '#classified_names' do
    it 'lists the rulable names and each served spelling resolve classifies, with its action type' do
      expect(names.classified_names).to include(
        'create_issue' => :write,
        'get_repository_file' => :read,
        'gitlab_get_repository_file' => :read,
        'gitlab_list_merge_requests' => :read,
        'gitlab_save_work_item' => :write
      )
    end

    it 'leaves out the names resolve gives no action type' do
      expect(names.classified_names.keys).not_to include('orbit_invoke_command', 'save_work_item')
    end

    it 'gives each name the action type resolve gives it' do
      names.classified_names.each { |name, type| expect(names.resolve(name)[:action_type]).to eq(type) }
    end
  end

  it 'looks up the MCP catalog of the root namespace once' do
    expect(Ai::ToolRules::GovernedMcpTools).to receive(:for).with(group).once.and_return(mcp_tools)

    names.resolve('gitlab_get_repository_file')
    names.resolve('create_issue')
  end

  it 'names the Duo CLI review tool by its rule when the flag is on for the root group' do
    stub_feature_flags(duo_cli_first_party_tools: group)

    expect(names.resolve('mcp__duo__review'))
      .to eq(tool_name: 'mcp__duo__review', governed: true, action_type: :read)
  end

  it 'leaves the Duo CLI review tool ungoverned when the flag is on only for another root group' do
    stub_feature_flags(duo_cli_first_party_tools: create(:group))

    expect(names.resolve('mcp__duo__review'))
      .to eq(tool_name: 'mcp__duo__review', governed: false, action_type: nil)
  end
end
