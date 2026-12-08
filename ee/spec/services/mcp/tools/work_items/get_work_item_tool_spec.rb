# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::WorkItems::GetWorkItemTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }

  let_it_be(:work_item) do
    create(:work_item, project: project, title: 'An issue', health_status: :on_track)
  end

  let(:arguments) { { project_id: project.id.to_s, work_item_iid: work_item.iid } }
  let(:tool) { described_class.new(current_user: user, params: arguments, version: '0.1.0', access_token: nil) }

  before_all do
    project.add_developer(user)
  end

  describe 'the EE query document' do
    it 'adds the EE feature selections on top of the CE base selection', :aggregate_failures do
      operation = tool.graphql_operation

      # EE fragments
      expect(operation).to include('healthStatus {', 'status {', 'agentPlan {')

      # CE base markers, so the EE fragment adds to the CE query and does not replace it
      expect(operation).to include('notes {', 'development {', 'reference(full: true)')
    end
  end

  describe '#execute with licensed features' do
    before do
      stub_licensed_features(issuable_health_status: true)
    end

    it 'returns the health status feature', :aggregate_failures do
      result = tool.execute

      expect(result[:isError]).to be(false)

      health_status = result[:structuredContent]['features']['healthStatus']
      expect(health_status['healthStatus']).to eq('onTrack')
    end
  end

  describe '#execute with an epic URL' do
    let_it_be(:group) { create(:group, :public) }
    let_it_be(:epic) { create(:epic, group: group, title: 'An epic') }

    let(:arguments) { { url: "https://gitlab.com/groups/#{group.full_path}/-/epics/#{epic.iid}" } }

    before_all do
      group.add_developer(user)
    end

    before do
      stub_licensed_features(epics: true)
    end

    it 'resolves the epic work item through its /-/epics/ URL', :aggregate_failures do
      result = tool.execute

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]['iid']).to eq(epic.iid.to_s)
      expect(result[:structuredContent]['title']).to eq('An epic')
      expect(result[:structuredContent]['workItemType']['name']).to eq('Epic')
    end

    context 'with the discussions facet' do
      let_it_be(:epic_thread) do
        create(:discussion_note, noteable: epic.work_item, namespace: group, project: nil, note: 'Epic thread')
      end

      let(:arguments) { super().merge(include: %w[discussions]) }

      it 'returns the discussions of the group-level work item', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)

        discussions = result[:structuredContent]['features']['notes']['discussions']['nodes']
        expect(discussions.size).to eq(1)
        expect(discussions.first).to include('resolvable' => true, 'resolved' => false)
        expect(discussions.first['notes']['nodes'].pluck('body')).to eq(['Epic thread'])
      end
    end
  end

  describe '#execute with an agent plan' do
    let_it_be(:work_item_with_plan) { create(:work_item, project: project, title: 'Planned issue') }
    let_it_be(:agent_plan) do
      create(:work_item_agent_plan, work_item: work_item_with_plan, content: 'Plan content', readiness_score: 75)
    end

    let(:arguments) { { project_id: project.id.to_s, work_item_iid: work_item_with_plan.iid } }

    before do
      stub_licensed_features(ai_workflows: true)
    end

    def agent_plan_feature(result)
      result[:structuredContent]['features']['agentPlan']
    end

    shared_examples 'returns the agent plan' do
      it 'returns the plan content and readinessScore', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(agent_plan_feature(result)).to include('content' => 'Plan content', 'readinessScore' => 75)
      end
    end

    shared_examples 'returns no agent plan' do
      it 'returns null for the agent plan feature', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(agent_plan_feature(result)).to be_nil
      end
    end

    it_behaves_like 'returns the agent plan'

    context 'when no agent plan exists' do
      let(:arguments) { { project_id: project.id.to_s, work_item_iid: work_item.iid } }

      it 'returns nil content and readinessScore', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(agent_plan_feature(result)).to include('content' => nil, 'readinessScore' => nil)
      end
    end

    context 'when the user is a reporter' do
      let(:user) { create(:user, reporter_of: project) }

      it_behaves_like 'returns the agent plan'
    end

    context 'when the user is a guest who is neither author nor assignee' do
      let(:user) { create(:user, guest_of: project) }

      it_behaves_like 'returns no agent plan'
    end

    context 'when workplan feature flag is disabled' do
      before do
        stub_feature_flags(workplan: false)
      end

      it_behaves_like 'returns no agent plan'
    end
  end
end
