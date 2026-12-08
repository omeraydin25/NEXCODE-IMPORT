# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Widgets::AgentPlan, feature_category: :team_planning do
  using RSpec::Parameterized::TableSyntax

  shared_context 'with a workplan work item' do
    let_it_be(:project) { create(:project) }
    let_it_be(:requester) { create(:user, developer_of: project) }
    let_it_be(:target_work_item) { create(:work_item, project: project) }

    def create_workplan_workflow(*traits, work_item: target_work_item)
      create(:duo_workflows_workflow, *traits, project: project, user: requester,
        issue_id: work_item.id, workflow_definition: 'workplan/v1')
    end
  end

  let_it_be(:work_item) { create(:work_item) }
  let_it_be(:agent_plan) do
    create(
      :work_item_agent_plan,
      work_item: work_item,
      content: '**plan**',
      readiness_score_feedback: '**needs acceptance criteria**'
    )
  end

  describe '.type' do
    subject { described_class.type }

    it { is_expected.to eq(:agent_plan) }
  end

  describe '.required_user_ability' do
    it { expect(described_class.required_user_ability).to eq(:read_work_item_agent_plan) }
  end

  describe '.api_symbol' do
    subject { described_class.api_symbol }

    it { is_expected.to eq(:agent_plan_widget) }
  end

  describe '#content' do
    subject { described_class.new(work_item).content }

    it { is_expected.to eq('**plan**') }

    context 'when agent plan does not exist' do
      let_it_be(:work_item_without_plan) { create(:work_item) }

      subject { described_class.new(work_item_without_plan).content }

      it { is_expected.to be_nil }
    end
  end

  describe '#content_html' do
    subject { described_class.new(work_item).content_html }

    it { is_expected.to be_present }

    context 'when agent plan does not exist' do
      let_it_be(:work_item_without_plan) { create(:work_item) }

      subject { described_class.new(work_item_without_plan).content_html }

      it { is_expected.to be_nil }
    end
  end

  describe '#readiness_score_feedback' do
    subject { described_class.new(work_item).readiness_score_feedback }

    it { is_expected.to eq('**needs acceptance criteria**') }

    context 'when agent plan does not exist' do
      let_it_be(:work_item_without_plan) { create(:work_item) }

      subject { described_class.new(work_item_without_plan).readiness_score_feedback }

      it { is_expected.to be_nil }
    end
  end

  describe '#readiness_score_feedback_html' do
    subject { described_class.new(work_item).readiness_score_feedback_html }

    it { is_expected.to be_present }

    context 'when agent plan does not exist' do
      let_it_be(:work_item_without_plan) { create(:work_item) }

      subject { described_class.new(work_item_without_plan).readiness_score_feedback_html }

      it { is_expected.to be_nil }
    end
  end

  describe '#ai_planning_enabled?' do
    subject { described_class.new(work_item).ai_planning_enabled? }

    it { is_expected.to be(false) }

    context 'when AI planning is enabled' do
      let_it_be(:planned_work_item) { create(:work_item) }

      before_all do
        create(:work_item_agent_plan, work_item: planned_work_item, ai_planning_enabled: true)
      end

      subject { described_class.new(planned_work_item).ai_planning_enabled? }

      it { is_expected.to be(true) }
    end

    context 'when agent plan does not exist' do
      let_it_be(:work_item_without_plan) { create(:work_item) }

      subject { described_class.new(work_item_without_plan).ai_planning_enabled? }

      it { is_expected.to be(false) }
    end
  end

  describe '#has_content?' do
    subject { described_class.new(work_item).has_content? }

    it { is_expected.to be(true) }

    context 'when the plan has no content' do
      let_it_be(:planned_work_item) { create(:work_item) }

      before_all do
        create(:work_item_agent_plan, work_item: planned_work_item, ai_planning_enabled: true, content: nil)
      end

      subject { described_class.new(planned_work_item).has_content? }

      it { is_expected.to be(false) }
    end

    context 'when agent plan does not exist' do
      let_it_be(:work_item_without_plan) { create(:work_item) }

      subject { described_class.new(work_item_without_plan).has_content? }

      it { is_expected.to be(false) }
    end
  end

  describe '.generation_status_for' do
    include_context 'with a workplan work item'

    subject(:generation_status) do
      described_class.generation_status_for(
        described_class.latest_workplan_workflows_for([target_work_item.id])[target_work_item.id]
      )
    end

    context 'when no workplan/v1 workflow has ever run for the work item' do
      it { is_expected.to eq(:not_started) }
    end

    context 'when the only workflow for the work item belongs to another flow' do
      before do
        create(:duo_workflows_workflow, :finished, project: project, user: requester,
          issue_id: target_work_item.id, workflow_definition: 'software_development')
      end

      it { is_expected.to eq(:not_started) }
    end

    context 'when a workplan/v1 workflow exists for the work item' do
      where(:workflow_status, :expected_status) do
        :running                     | :generating
        :input_required              | :needs_input
        :plan_approval_required      | :needs_input
        :tool_call_approval_required | :needs_input
        :finished                    | :completed
        :failed                      | :failed
        # Canceled by a user, so it is reported apart from a failed generation.
        :stopped                     | :canceled
      end

      with_them do
        before do
          create_workplan_workflow(workflow_status)
        end

        it { is_expected.to eq(expected_status) }
      end
    end

    context 'when an older workflow finished but a newer one is still running' do
      before do
        create_workplan_workflow(:finished)
        create_workplan_workflow(:running)
      end

      it 'reflects the most recent workflow' do
        expect(generation_status).to eq(:generating)
      end
    end
  end

  describe '#readiness_score_status' do
    let_it_be(:project) { create(:project) }
    let_it_be(:requester) { create(:user, developer_of: project) }
    let_it_be(:scored_work_item) { create(:work_item, project: project) }

    before_all do
      create(:work_item_agent_plan, work_item: scored_work_item, readiness_score: 0)
    end

    def create_workplan_workflow(work_item, *traits, created_at: Time.current)
      create(:duo_workflows_workflow, *traits, project: project, user: requester,
        issue_id: work_item.id, workflow_definition: 'workplan/v1', created_at: created_at)
    end

    def status_for(work_item, workflow)
      described_class.new(work_item.reload).readiness_score_status(workflow)
    end

    it 'returns evaluated when a score exists and no flow has run' do
      expect(status_for(scored_work_item, nil)).to eq(:evaluated)
    end

    it 'returns evaluated when a score exists and the latest flow finished' do
      expect(status_for(scored_work_item, create_workplan_workflow(scored_work_item, :finished))).to eq(:evaluated)
    end

    context 'when regenerating a plan that already has a score' do
      let(:work_item) { create(:work_item, project: project) }
      let!(:agent_plan) do
        travel_to(1.hour.ago) do
          create(:work_item_agent_plan, work_item: work_item, content: 'Old', readiness_score: 80)
        end
      end

      let(:workflow) { create_workplan_workflow(work_item, :running, created_at: 1.minute.ago) }

      it 'keeps reporting the old score before the new plan is written' do
        expect(status_for(work_item, workflow)).to eq(:evaluated)
      end

      it 'returns evaluating once the new plan is written' do
        agent_plan.update!(content: 'New')

        expect(status_for(work_item, workflow)).to eq(:evaluating)
      end
    end

    where(:workflow_status, :plan_written, :expected_status) do
      nil                          | :before_run | :not_evaluated
      :running                     | nil         | :not_evaluated
      :running                     | :before_run | :not_evaluated
      :running                     | :during_run | :evaluating
      :input_required              | :during_run | :not_evaluated
      :tool_call_approval_required | :during_run | :not_evaluated
      :finished                    | :during_run | :not_evaluated
      :failed                      | :during_run | :failed
      :failed                      | :before_run | :not_evaluated
      :failed                      | nil         | :not_evaluated
      :stopped                     | :during_run | :canceled
      :stopped                     | :before_run | :not_evaluated
      :stopped                     | nil         | :not_evaluated
    end

    with_them do
      it 'derives the status from the latest workflow and plan when there is no score' do
        work_item = create(:work_item, project: project)
        create(:work_item_agent_plan, work_item: work_item, content: plan_written ? 'Plan' : nil)
        started_at = plan_written == :before_run ? 1.minute.from_now : 1.minute.ago
        workflow = workflow_status && create_workplan_workflow(work_item, workflow_status, created_at: started_at)

        expect(status_for(work_item, workflow)).to eq(expected_status)
      end
    end

    where(:workflow_status) { [:failed, :stopped] }

    with_them do
      it 'returns not_evaluated when the work item has no agent plan record' do
        work_item = create(:work_item, project: project)
        workflow = create_workplan_workflow(work_item, workflow_status, created_at: 1.minute.ago)

        expect(status_for(work_item, workflow)).to eq(:not_evaluated)
      end
    end

    where(:workflow_status, :expected_status) do
      :failed  | :failed
      :running | :evaluating
    end

    with_them do
      it 'does not read the plan content from object storage' do
        work_item = create(:work_item, project: project)
        create(:work_item_agent_plan, work_item: work_item, content: 'Plan')
        workflow = create_workplan_workflow(work_item, workflow_status, created_at: 1.minute.ago)
        widget = described_class.new(work_item.reload)

        expect(work_item.agent_plan).not_to receive(:read_external_payload)

        expect(widget.readiness_score_status(workflow)).to eq(expected_status)
      end
    end
  end

  describe '.latest_workplan_workflows_for' do
    let_it_be(:project) { create(:project) }
    let_it_be(:requester) { create(:user, developer_of: project) }
    let_it_be(:target_work_item) { create(:work_item, project: project) }

    it 'returns a result for every requested work item in a single query', :aggregate_failures do
      other_work_item = create(:work_item, project: project)
      create(:duo_workflows_workflow, :finished, project: project, user: requester,
        issue_id: target_work_item.id, workflow_definition: 'workplan/v1')

      result = nil
      expect { result = described_class.latest_workplan_workflows_for([target_work_item.id, other_work_item.id]) }
        .not_to exceed_query_limit(1)

      expect(result.keys).to eq([target_work_item.id])
    end

    it 'returns the latest workplan workflow per work item and omits work items without one', :aggregate_failures do
      other_work_item = create(:work_item, project: project)
      create(:duo_workflows_workflow, :finished, project: project, user: requester,
        issue_id: target_work_item.id, workflow_definition: 'workplan/v1')
      latest = create(:duo_workflows_workflow, :running, project: project, user: requester,
        issue_id: target_work_item.id, workflow_definition: 'workplan/v1')

      result = described_class.latest_workplan_workflows_for([target_work_item.id, other_work_item.id])

      expect(result.keys).to eq([target_work_item.id])
      expect(result[target_work_item.id].id).to eq(latest.id)
    end
  end

  describe '#latest_workflow' do
    include_context 'with a workplan work item'

    subject(:latest_workflow) { described_class.new(target_work_item).latest_workflow }

    context 'when no workplan/v1 workflow has ever run for the work item' do
      it { is_expected.to be_nil }
    end

    context 'when the only workflow for the work item belongs to another flow' do
      before do
        create(:duo_workflows_workflow, :running, project: project, user: requester,
          issue_id: target_work_item.id, workflow_definition: 'software_development')
      end

      it { is_expected.to be_nil }
    end

    context 'when several workplan/v1 workflows ran for the work item' do
      it 'returns the most recent one in a single query', :aggregate_failures do
        create_workplan_workflow(:failed)
        newest_workflow = create_workplan_workflow(:running)
        create_workplan_workflow(:finished, work_item: create(:work_item, project: project))

        workflow = nil
        expect { workflow = latest_workflow }.not_to exceed_query_limit(1)

        expect(workflow).to eq(newest_workflow)
      end
    end
  end

  describe '#workplan_questions' do
    let_it_be(:project) { create(:project) }
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:developer) { create(:user, developer_of: project) }
    let_it_be(:other_user) { create(:user, developer_of: project) }

    let(:widget) { described_class.new(work_item) }

    it 'builds a WorkplanQuestions for the work item and user' do
      expect(::Ai::DuoWorkflows::WorkplanQuestions).to receive(:new).with(work_item, developer).and_call_original

      expect(widget.workplan_questions(developer)).to be_a(::Ai::DuoWorkflows::WorkplanQuestions)
    end

    it 'memoizes the result per user', :aggregate_failures do
      expect(widget.workplan_questions(developer)).to equal(widget.workplan_questions(developer))
      expect(widget.workplan_questions(developer)).not_to equal(widget.workplan_questions(other_user))
    end
  end
end
