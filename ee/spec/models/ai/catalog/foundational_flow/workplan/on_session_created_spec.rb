# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::Workplan::OnSessionCreated, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let(:work_item) { create(:work_item, project: project) }

  before do
    stub_licensed_features(ai_workflows: true)
  end

  describe '.call' do
    it 'enables AI planning for a work item' do
      expect { described_class.call(resource: work_item) }
        .to change { work_item.reload.ai_planning_enabled? }.from(false).to(true)
    end

    it 'enables AI planning for the work item of an issue' do
      issue = Issue.find(work_item.id)

      expect { described_class.call(resource: issue) }
        .to change { work_item.reload.ai_planning_enabled? }.from(false).to(true)
    end

    it 'does nothing when the work item of an issue no longer exists' do
      issue = build_stubbed(:issue, project: project, id: non_existing_record_id)

      expect(::WorkItems::AgentPlan).not_to receive(:enable_ai_planning_for)

      described_class.call(resource: issue)
    end

    context 'when the work item does not have the agent plan widget' do
      before do
        stub_licensed_features(ai_workflows: false)
      end

      it 'does not create an agent plan' do
        described_class.call(resource: work_item)

        expect(work_item.reload.agent_plan).to be_nil
      end
    end

    context 'when the agent plan cannot be saved' do
      before do
        allow_next_instance_of(::WorkItems::AgentPlan) do |plan|
          allow(plan).to receive(:save) do
            plan.errors.add(:base, 'Something went wrong')
            false
          end
        end
      end

      it 'tracks the failure' do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(ActiveRecord::RecordInvalid), work_item_id: work_item.id)

        described_class.call(resource: work_item)
      end
    end

    context 'when enabling AI planning raises' do
      let(:error) { ActiveRecord::StatementInvalid.new('timeout') }

      before do
        allow(::WorkItems::AgentPlan).to receive(:enable_ai_planning_for).and_raise(error)
      end

      it 'tracks the error without raising' do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception).with(error, work_item_id: work_item.id)

        expect { described_class.call(resource: work_item) }.not_to raise_error
      end
    end
  end
end
