# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Governance::ToolRisk, feature_category: :compliance_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:group) { create(:group) }

  let(:duo) { Ai::Governance::Session.sources.fetch(:gitlab_duo) }
  let(:compliance_api) { Ai::Governance::Session.sources.fetch(:claude_code_compliance_api) }
  let(:glab) { Ai::Governance::Session.sources.fetch(:claude_code_glab) }
  let(:mcp_tools) do
    Ai::ToolRules::GovernedMcpTools.new(
      'get_repository_file' => { identities: ['get_repository_file'], action_type: :read }
    )
  end

  subject(:tool_risk) { described_class.new(group) }

  before do
    allow(Ai::ToolRules::GovernedMcpTools).to receive(:for).with(group).and_return(mcp_tools)
  end

  describe '#of' do
    where(:tool_name, :source_name, :agent_type, :risk) do
      'create_issue'               | :duo            | nil           | :write
      'run_command'                | :duo            | nil           | :destroy
      'gitlab_get_repository_file' | :duo            | nil           | :read
      'Bash'                       | :glab           | 'claude-code' | :destroy
      # The Compliance API's tool names are not verified yet.
      'Bash'                       | :compliance_api | 'claude-code' | :unclassified
      # Codex has no Read tool, so the name means nothing there.
      'Read'                       | :glab           | 'codex'       | :unclassified
    end

    with_them do
      it 'classifies the call as the Tool calls by risk card counts it' do
        tool_call = { tool_name: tool_name, source: public_send(source_name), agent_type: agent_type }

        expect(tool_risk.of(tool_call)).to eq(risk)
      end
    end
  end

  describe '#recorded_names' do
    it 'lists the names of a risk, by name and for each agent', :aggregate_failures do
      names = tool_risk.recorded_names(:destroy)

      expect(names[:named]).to include('run_command')
      expect(names[:named]).not_to include('create_issue', 'Bash')
      expect(names[:by_agent]['claude-code']).to include('Bash')
      expect(names[:by_agent]['claude-code']).not_to include('Read')
    end

    it 'lists every classified name for unclassified, which a call must not have', :aggregate_failures do
      names = tool_risk.recorded_names(:unclassified)

      expect(names[:named]).to include('run_command', 'create_issue', 'gitlab_get_repository_file')
      expect(names[:named]).not_to include('Bash')
      expect(names[:by_agent]['claude-code']).to include('Bash', 'Read')
    end

    it 'agrees with #of for every name it lists' do
      %i[read write destroy].each do |risk|
        names = tool_risk.recorded_names(risk)

        names[:named].each { |name| expect(tool_risk.of(tool_name: name, source: duo)).to eq(risk) }
        names[:by_agent].each do |agent_type, list|
          list.each do |name|
            expect(tool_risk.of(tool_name: name, source: glab, agent_type: agent_type)).to eq(risk)
          end
        end
      end
    end
  end
end
