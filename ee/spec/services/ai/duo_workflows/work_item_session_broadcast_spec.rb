# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::WorkItemSessionBroadcast, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let_it_be(:issue) { create(:issue, project: project) }

  subject(:broadcast) { described_class.new(workflow) }

  describe '#applicable?' do
    context 'when the session is linked to a work item' do
      let(:workflow) { build(:duo_workflows_workflow, project: project, issue: issue) }

      it { is_expected.to be_applicable }
    end

    context 'when the session has no work item' do
      let(:workflow) { build(:duo_workflows_workflow, project: project) }

      it { is_expected.not_to be_applicable }
    end

    context 'when the session is a chat session' do
      let(:workflow) { build(:duo_workflows_workflow, :agentic_chat, project: project, issue: issue) }

      it { is_expected.not_to be_applicable }
    end
  end

  describe '#execute' do
    let(:workflow) { create(:duo_workflows_workflow, project: project, issue: issue) }

    let(:worker) { WorkItems::BroadcastAiSessionChangeWorker }

    before do
      stub_licensed_features(ai_workflows: true)
      allow(worker).to receive(:perform_in)
    end

    it 'schedules a broadcast for a session linked to a work item' do
      broadcast.execute

      expect(worker).to have_received(:perform_in).with(worker::DELAY, issue.id).once
    end

    context 'when the session has no work item' do
      let(:workflow) { create(:duo_workflows_workflow, project: project) }

      it 'does not broadcast' do
        broadcast.execute

        expect(worker).not_to have_received(:perform_in)
      end
    end

    context 'when the session is a chat session' do
      let(:workflow) { create(:duo_workflows_workflow, :agentic_chat, project: project, issue: issue) }

      it 'does not broadcast' do
        broadcast.execute

        expect(worker).not_to have_received(:perform_in)
      end
    end

    context 'when the session container is not licensed for AI workflows' do
      before do
        stub_licensed_features(ai_workflows: false)
      end

      it 'does not broadcast' do
        broadcast.execute

        expect(worker).not_to have_received(:perform_in)
      end
    end

    context 'when the feature flag is enabled for another root namespace' do
      before do
        stub_feature_flags(work_items_realtime_ai_sessions: create(:group))
      end

      it 'does not broadcast' do
        broadcast.execute

        expect(worker).not_to have_received(:perform_in)
      end
    end

    context 'when the feature flag is enabled for the session root namespace' do
      let_it_be(:root_group) { create(:group) }
      let_it_be(:nested_project) { create(:project, group: create(:group, parent: root_group)) }
      let_it_be(:nested_issue) { create(:issue, project: nested_project) }

      let(:workflow) { create(:duo_workflows_workflow, project: nested_project, issue: nested_issue) }

      before do
        stub_feature_flags(work_items_realtime_ai_sessions: root_group)
      end

      it 'schedules a broadcast' do
        broadcast.execute

        expect(worker).to have_received(:perform_in).with(worker::DELAY, nested_issue.id).once
      end
    end

    context 'when the feature flag is disabled and the session root namespace is loaded' do
      let(:workflow) do
        id = create(:duo_workflows_workflow, :running, project: project, issue: issue).id
        Ai::DuoWorkflows::Workflow.preload(project: :namespace).find(id).tap { |w| w.project.root_ancestor }
      end

      before do
        stub_feature_flags(work_items_realtime_ai_sessions: false)
      end

      it 'runs no queries' do
        broadcast

        expect { broadcast.execute }.not_to exceed_query_limit(0)
      end
    end

    context 'when scheduling the broadcast raises' do
      before do
        allow(worker).to receive(:perform_in).and_raise(StandardError)
      end

      it 'tracks the exception without raising' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(StandardError, workflow_id: workflow.id)

        expect { broadcast.execute }.not_to raise_error
      end
    end
  end
end
