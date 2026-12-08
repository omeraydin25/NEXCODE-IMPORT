# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::AgentAttribution, feature_category: :permissions do
  let_it_be(:merge_request) { create(:merge_request) }
  let_it_be(:agent) { create(:user, :service_account) }

  describe 'associations' do
    it { is_expected.to belong_to(:merge_request) }
    it { is_expected.to belong_to(:project) }
    it { is_expected.to belong_to(:agent).class_name('User') }
  end

  describe '.record' do
    it 'records the agent against the merge request and its target project' do
      described_class.record(merge_request: merge_request, agent: agent)

      expect(described_class.sole).to have_attributes(
        merge_request_id: merge_request.id,
        project_id: merge_request.target_project_id,
        agent_user_id: agent.id
      )
    end

    it 'keeps the first agent when recorded twice' do
      other_agent = create(:user, :service_account)

      described_class.record(merge_request: merge_request, agent: agent)
      described_class.record(merge_request: merge_request, agent: other_agent)

      expect(described_class.pluck(:agent_user_id)).to eq([agent.id])
    end
  end

  describe 'when the merge request is deleted' do
    it 'deletes the attribution' do
      other_merge_request = create(:merge_request)
      attribution = create(:merge_request_agent_attribution, merge_request: other_merge_request)
      owner = other_merge_request.project.first_owner

      Issuable::DestroyService.new(container: other_merge_request.project, current_user: owner)
        .execute(other_merge_request)

      expect { attribution.reload }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe 'when the project is deleted' do
    it 'deletes the attribution' do
      other_merge_request = create(:merge_request)
      project = other_merge_request.project
      attribution = create(:merge_request_agent_attribution, merge_request: other_merge_request)

      Projects::DestroyService.new(project, project.first_owner).execute

      expect { attribution.reload }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe 'when the agent is deleted' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let!(:model) { create(:merge_request_agent_attribution, merge_request: create(:merge_request)) }
      let!(:parent) { model.agent }
    end
  end
end
