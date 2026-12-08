# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::WorkItems::Widgets::AgentPlanType, feature_category: :team_planning do
  include GraphqlHelpers

  using RSpec::Parameterized::TableSyntax

  let(:fields) do
    %i[type content content_html readiness_score readiness_score_feedback readiness_score_feedback_html
      ai_planning_enabled readiness_score_status generation_status latest_workflow_id questions
      open_questions_count has_content updated_at software_factory]
  end

  specify { expect(described_class.graphql_name).to eq('WorkItemWidgetAgentPlan') }

  specify { expect(described_class).to have_graphql_fields(fields) }

  describe 'field call count limits' do
    it 'limits content field call count to 1' do
      expect(described_class.fields['content'].extensions).to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits contentHtml field call count to 1' do
      expect(described_class.fields['contentHtml'].extensions).to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits readinessScoreFeedback field call count to 1' do
      expect(described_class.fields['readinessScoreFeedback'].extensions)
        .to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits readinessScoreFeedbackHtml field call count to 1' do
      expect(described_class.fields['readinessScoreFeedbackHtml'].extensions)
        .to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits questions field call count to 1' do
      expect(described_class.fields['questions'].extensions)
        .to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits latestWorkflowId field call count to 1' do
      expect(described_class.fields['latestWorkflowId'].extensions)
        .to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits softwareFactory field call count to 1' do
      expect(described_class.fields['softwareFactory'].extensions)
        .to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end

    it 'limits openQuestionsCount field call count to 1' do
      expect(described_class.fields['openQuestionsCount'].extensions)
        .to include(a_kind_of(::Gitlab::Graphql::Limit::FieldCallCount))
    end
  end

  shared_examples 'a field gated by workplan on the root ancestor' do
    context 'when workplan is enabled only for the root group' do
      before do
        stub_feature_flags(workplan: root_group)
      end

      it 'resolves the field' do
        expect(field_value).to be_present
      end
    end

    context 'when workplan is enabled only for the subgroup' do
      before do
        stub_feature_flags(workplan: subgroup)
      end

      it 'returns nil' do
        expect(field_value).to be_nil
      end
    end

    context 'when workplan is enabled only for the user' do
      before do
        stub_feature_flags(workplan: user)
      end

      it 'returns nil' do
        expect(field_value).to be_nil
      end
    end
  end

  describe '#updated_at' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project) }
    let_it_be(:updated_time) { Time.zone.parse('2026-01-02 12:00:00') }

    let(:widget) { ::WorkItems::Widgets::AgentPlan.new(work_item) }

    context 'when the work item has an agent plan' do
      let_it_be(:work_item) { create(:work_item, project: project) }

      before_all do
        create(:work_item_agent_plan, work_item: work_item, updated_at: updated_time)
      end

      it 'returns the plan update time' do
        expect(resolve_field(:updated_at, widget, current_user: user)).to eq(updated_time)
      end
    end

    context 'when the agent plan row has blank content' do
      let_it_be(:work_item) { create(:work_item, project: project) }

      before_all do
        create(:work_item_agent_plan, work_item: work_item, content: nil, readiness_score: 50,
          updated_at: updated_time)
      end

      it 'returns nil' do
        expect(resolve_field(:updated_at, widget, current_user: user)).to be_nil
      end
    end

    context 'when the work item has no agent plan' do
      let_it_be(:work_item) { create(:work_item, project: project) }

      it 'returns nil' do
        expect(resolve_field(:updated_at, widget, current_user: user)).to be_nil
      end
    end
  end

  describe '#readiness_score' do
    let_it_be(:user) { create(:user) }
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:project) { create(:project, group: subgroup) }
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:agent_plan) { create(:work_item_agent_plan, work_item: work_item, readiness_score: 80) }

    let(:widget) { ::WorkItems::Widgets::AgentPlan.new(work_item) }

    subject(:readiness_score) { resolve_field(:readiness_score, widget, current_user: user) }

    it 'returns the readiness_score' do
      expect(readiness_score).to eq(80)
    end

    it_behaves_like 'a field gated by workplan on the root ancestor' do
      let(:field_value) { readiness_score }
    end

    context 'when workplan feature flag is disabled' do
      before do
        stub_feature_flags(workplan: false)
      end

      it 'returns nil' do
        expect(readiness_score).to be_nil
      end
    end

    context 'when readiness_score is nil' do
      let_it_be(:work_item) { create(:work_item, project: project) }
      let_it_be(:agent_plan) { create(:work_item_agent_plan, work_item: work_item, readiness_score: nil) }

      it 'returns nil' do
        expect(readiness_score).to be_nil
      end
    end
  end

  describe '#readiness_score_status' do
    let_it_be(:user) { create(:user) }
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:agent_plan) { create(:work_item_agent_plan, work_item: work_item, readiness_score: nil) }

    let(:widget) { ::WorkItems::Widgets::AgentPlan.new(work_item) }

    subject(:status) { sync(resolve_field(:readiness_score_status, widget, current_user: user)) }

    context 'when workplan feature flag is enabled for the root namespace' do
      before do
        stub_feature_flags(workplan: group)
      end

      it 'returns not_evaluated when no workflow ran' do
        expect(status).to eq(:not_evaluated)
      end

      context 'when the workplan flow is running' do
        let_it_be_with_reload(:running_work_item) { create(:work_item, project: project) }

        let(:running_widget) { ::WorkItems::Widgets::AgentPlan.new(running_work_item) }

        subject(:running_status) do
          sync(resolve_field(:readiness_score_status, running_widget, current_user: user))
        end

        before do
          create(:duo_workflows_workflow, :running, project: project, user: user,
            issue_id: running_work_item.id, workflow_definition: 'workplan/v1', created_at: 1.minute.ago)
        end

        it 'returns not_evaluated before the plan is written' do
          expect(running_status).to eq(:not_evaluated)
        end

        it 'returns evaluating once the plan is written' do
          create(:work_item_agent_plan, work_item: running_work_item, content: 'Plan')

          expect(running_status).to eq(:evaluating)
        end

        it 'returns evaluated when a score exists and the plan predates the run' do
          travel_to(1.hour.ago) do
            create(:work_item_agent_plan, work_item: running_work_item, content: 'Plan', readiness_score: 80)
          end

          expect(running_status).to eq(:evaluated)
        end

        it 'returns evaluating when a score exists and the plan was rewritten during the run' do
          create(:work_item_agent_plan, work_item: running_work_item, content: 'Plan', readiness_score: 80)

          expect(running_status).to eq(:evaluating)
        end
      end

      context 'when the latest workplan flow ended unsuccessfully' do
        where(:workflow_trait, :has_plan, :expected_status) do
          :failed  | true  | :failed
          :failed  | false | :not_evaluated
          :stopped | true  | :canceled
          :stopped | false | :not_evaluated
        end

        with_them do
          it 'derives the status from the flow and the plan' do
            ended_work_item = create(:work_item, project: project)
            create(:duo_workflows_workflow, workflow_trait, project: project, user: user,
              issue_id: ended_work_item.id, workflow_definition: 'workplan/v1', created_at: 1.minute.ago)
            create(:work_item_agent_plan, work_item: ended_work_item, content: has_plan ? 'Plan' : nil)

            ended_widget = ::WorkItems::Widgets::AgentPlan.new(ended_work_item)

            expect(sync(resolve_field(:readiness_score_status, ended_widget, current_user: user)))
              .to eq(expected_status)
          end
        end
      end
    end

    context 'when workplan feature flag is disabled' do
      before do
        stub_feature_flags(workplan: false)
      end

      it 'returns nil' do
        expect(status).to be_nil
      end
    end
  end

  describe '#readiness_score_feedback' do
    let_it_be(:user) { create(:user) }
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:project) { create(:project, group: subgroup) }
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:agent_plan) do
      create(:work_item_agent_plan, work_item: work_item, readiness_score_feedback: 'Add more detail.')
    end

    let(:widget) { ::WorkItems::Widgets::AgentPlan.new(work_item) }

    subject(:feedback) { resolve_field(:readiness_score_feedback, widget, current_user: user) }

    it 'returns the readiness_score_feedback' do
      expect(feedback).to eq('Add more detail.')
    end

    it_behaves_like 'a field gated by workplan on the root ancestor' do
      let(:field_value) { feedback }
    end

    context 'when workplan feature flag is disabled' do
      before do
        stub_feature_flags(workplan: false)
      end

      it 'returns nil without touching the attribute' do
        expect(widget).not_to receive(:readiness_score_feedback)

        expect(feedback).to be_nil
      end
    end

    context 'when readiness_score_feedback is nil' do
      let_it_be(:work_item) { create(:work_item, project: project) }
      let_it_be(:agent_plan) { create(:work_item_agent_plan, work_item: work_item) }

      it 'returns nil' do
        expect(feedback).to be_nil
      end
    end
  end

  describe '#readiness_score_feedback_html' do
    let_it_be(:user) { create(:user) }
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:project) { create(:project, group: subgroup) }
    let_it_be(:work_item) { create(:work_item, project: project) }
    let_it_be(:agent_plan) do
      create(:work_item_agent_plan, work_item: work_item, readiness_score_feedback: 'Add more **detail**.')
    end

    let(:widget) { ::WorkItems::Widgets::AgentPlan.new(work_item) }

    subject(:feedback_html) { resolve_field(:readiness_score_feedback_html, widget, current_user: user) }

    it 'renders the feedback markdown' do
      expect(feedback_html).to match(%r{<strong[^>]*>detail</strong>})
    end

    it_behaves_like 'a field gated by workplan on the root ancestor' do
      let(:field_value) { feedback_html }
    end

    context 'when workplan feature flag is disabled' do
      before do
        stub_feature_flags(workplan: false)
      end

      it 'returns nil' do
        expect(feedback_html).to be_nil
      end
    end

    context 'when readiness_score_feedback is nil' do
      let_it_be(:work_item) { create(:work_item, project: project) }
      let_it_be(:agent_plan) { create(:work_item_agent_plan, work_item: work_item) }

      it 'returns nil' do
        expect(feedback_html).to be_nil
      end
    end

    it 'does not fire a plan read event' do
      expect(described_class).not_to receive(:track_agent_plan_read)

      feedback_html
    end
  end

  describe '.track_agent_plan_read' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project, reporters: user) }
    let_it_be_with_reload(:work_item) { create(:work_item, project: project, author: user) }

    let(:widget) { ::WorkItems::Widgets::AgentPlan.new(work_item) }
    let(:tracking_service) { instance_double(::Gitlab::WorkItems::Instrumentation::TrackingService) }

    before do
      allow(::Gitlab::WorkItems::Instrumentation::TrackingService)
        .to receive_messages(new: tracking_service, current_source: 'ai_workflows')
      allow(tracking_service).to receive(:execute)
    end

    context 'when the agent plan has content' do
      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Some plan')
        work_item.reload
      end

      it 'fires a read event with the source dimension', :aggregate_failures do
        described_class.track_agent_plan_read(widget, user)

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).to have_received(:new).with(
          work_item: work_item,
          current_user: user,
          event: ::Gitlab::WorkItems::Instrumentation::EventActions::AGENT_PLAN_READ,
          extra_properties: { source: 'ai_workflows', work_item_id: widget.work_item.id }
        )
        expect(tracking_service).to have_received(:execute)
      end

      it 'includes the workflow id from the request context', :aggregate_failures do
        ::Gitlab::ApplicationContext.with_context(duo_workflow_id: '7') do
          described_class.track_agent_plan_read(widget, user)
        end

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).to have_received(:new).with(
          hash_including(extra_properties: { source: 'ai_workflows', work_item_id: widget.work_item.id,
                                             workflow_id: 7 })
        )
      end

      it 'fires only once per work item within a request', :request_store, :aggregate_failures do
        described_class.track_agent_plan_read(widget, user)
        described_class.track_agent_plan_read(widget, user)

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).to have_received(:new).once
        expect(tracking_service).to have_received(:execute).once
      end

      it 'fires again when SafeRequestStore is inactive (no request boundary)' do
        described_class.track_agent_plan_read(widget, user)
        described_class.track_agent_plan_read(widget, user)

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).to have_received(:new).twice
      end

      context 'when there is no authenticated user' do
        before do
          described_class.track_agent_plan_read(widget, nil)
        end

        it 'does not fire a read event' do
          expect(::Gitlab::WorkItems::Instrumentation::TrackingService).not_to have_received(:new)
        end
      end
    end

    context 'when the agent plan has no content' do
      before do
        described_class.track_agent_plan_read(widget, user)
      end

      it 'does not fire a read event' do
        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).not_to have_received(:new)
      end
    end

    context 'when the widget is nil' do
      before do
        described_class.track_agent_plan_read(nil, user)
      end

      it 'does not fire a read event' do
        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).not_to have_received(:new)
      end
    end
  end
end
