# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::WorkItems::CreateWorkItemTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, developers: [user]) }

  describe 'agent plan' do
    let(:params) { { project_id: project.id.to_s, title: 'MCP work item', type_name: 'Issue' } }
    let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

    context 'when ai_workflows is licensed' do
      before do
        stub_licensed_features(ai_workflows: true)
      end

      it 'creates a work item without an agent plan' do
        result = tool.execute

        expect(result[:isError]).to be(false)

        created = GlobalID::Locator.locate(result[:structuredContent]['id'])
        expect(created.agent_plan).to be_nil
      end

      context 'when agent_plan content is also supplied' do
        let(:params) do
          {
            project_id: project.id.to_s,
            title: 'MCP work item with plan',
            type_name: 'Issue',
            agent_plan: 'Plan content from MCP'
          }
        end

        it 'preserves the supplied content and enables AI planning', :aggregate_failures do
          result = tool.execute

          expect(result[:isError]).to be(false)

          created = GlobalID::Locator.locate(result[:structuredContent]['id'])
          expect(created.agent_plan).to be_present
          expect(created.agent_plan.content).to eq('Plan content from MCP')
          expect(created.agent_plan.ai_planning_enabled).to be(true)
        end
      end
    end
  end
end
