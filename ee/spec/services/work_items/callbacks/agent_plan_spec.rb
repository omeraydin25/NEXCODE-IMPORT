# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Callbacks::AgentPlan, feature_category: :team_planning do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, planners: user) }
  let_it_be_with_reload(:work_item) { create(:work_item, project: project, author: user) }

  let(:current_user) { user }
  let(:params) { {} }
  let(:callback) { described_class.new(issuable: work_item, current_user: current_user, params: params) }

  shared_examples 'agent plan is unchanged' do
    it 'does not change agent plan' do
      expect { subject }.not_to change { work_item.reload.agent_plan&.content }
    end
  end

  describe '#before_create' do
    subject(:before_create_callback) { callback.before_create }

    context 'when content param is present' do
      let(:params) { { content: 'New plan content' } }

      it 'builds an agent plan', :aggregate_failures do
        before_create_callback

        expect(work_item.agent_plan).to be_present
        expect(work_item.agent_plan.content).to eq('New plan content')
        expect(work_item.agent_plan.namespace).to eq(work_item.namespace)
      end

      it 'enables AI planning' do
        before_create_callback

        expect(work_item.agent_plan.ai_planning_enabled).to be(true)
      end

      context 'when widget does not exist in type' do
        before do
          allow(callback).to receive(:excluded_in_new_type?).and_return(true)
        end

        it 'does not build an agent plan' do
          before_create_callback

          expect(work_item.agent_plan).to be_nil
        end
      end
    end

    context 'when only readiness_score param is present' do
      let(:params) { { readiness_score: 40 } }

      it 'builds an agent plan with the score and blank content' do
        before_create_callback

        expect(work_item.agent_plan).to be_present
        expect(work_item.agent_plan.readiness_score).to eq(40)
        expect(work_item.agent_plan.content).to be_blank
      end

      it 'enables AI planning so the score is visible' do
        before_create_callback

        expect(work_item.agent_plan.ai_planning_enabled).to be(true)
      end

      context 'when the workplan flag is disabled' do
        before do
          stub_feature_flags(workplan: false)
        end

        it 'raises a callback error' do
          expect { before_create_callback }.to raise_error(
            ::Issuable::Callbacks::Base::Error, /readiness_score field.*workplan/
          )
        end
      end

      context 'when the workplan flag is enabled only for the root namespace' do
        before do
          stub_feature_flags(workplan: project.root_ancestor)
        end

        it 'builds an agent plan with the score' do
          before_create_callback

          expect(work_item.agent_plan.readiness_score).to eq(40)
        end
      end
    end

    context 'when only readiness_score_feedback param is present' do
      let(:params) { { readiness_score_feedback: 'Add acceptance criteria.' } }

      it 'builds an agent plan with the feedback and blank content' do
        before_create_callback

        expect(work_item.agent_plan).to be_present
        expect(work_item.agent_plan.readiness_score_feedback).to eq('Add acceptance criteria.')
        expect(work_item.agent_plan.content).to be_blank
      end

      context 'when the workplan flag is disabled' do
        before do
          stub_feature_flags(workplan: false)
        end

        it 'raises a callback error' do
          expect { before_create_callback }.to raise_error(
            ::Issuable::Callbacks::Base::Error, /readiness_score_feedback field.*workplan/
          )
        end
      end
    end

    context 'when content and readiness_score params are both present' do
      let(:params) { { content: 'Plan content', readiness_score: 40 } }

      it 'builds an agent plan with both' do
        before_create_callback

        expect(work_item.agent_plan.content).to eq('Plan content')
        expect(work_item.agent_plan.readiness_score).to eq(40)
      end
    end

    context 'when content param is not present' do
      let(:params) { {} }

      it_behaves_like 'agent plan is unchanged'
    end

    context 'when user does not have permission' do
      let_it_be(:guest) { create(:user) }

      let(:current_user) { guest }
      let(:params) { { content: 'New plan content' } }

      it_behaves_like 'agent plan is unchanged'
    end
  end

  describe '#before_update' do
    subject(:before_update_callback) { callback.before_update }

    # Fresh per example: externally-stored fields don't roll back, so a shared id leaks saves.
    let!(:agent_plan) { create(:work_item_agent_plan, work_item: work_item, content: 'Original content') }

    context 'when content param is present' do
      let(:params) { { content: 'Updated content' } }

      it 'updates the agent plan content' do
        before_update_callback

        expect(work_item.agent_plan.content).to eq('Updated content')
      end

      it 'enables AI planning' do
        expect { before_update_callback }
          .to change { work_item.agent_plan.ai_planning_enabled }.from(false).to(true)
      end
    end

    context 'when the plan has a score and the content changes' do
      let(:params) { { content: 'Updated content' } }

      before do
        agent_plan.update!(readiness_score: 80, readiness_score_feedback: 'Looks good')
      end

      it 'discards the score and its feedback', :aggregate_failures do
        before_update_callback

        expect(work_item.agent_plan.readiness_score).to be_nil
        expect(work_item.agent_plan.readiness_score_feedback).to be_nil
      end

      context 'when the content is unchanged' do
        let(:params) { { content: 'Original content' } }

        it 'keeps the score' do
          before_update_callback

          expect(work_item.agent_plan.readiness_score).to eq(80)
        end
      end

      context 'when a new score is sent with the content' do
        let(:params) { { content: 'Updated content', readiness_score: 65 } }

        it 'applies the new score and discards the old feedback', :aggregate_failures do
          before_update_callback

          expect(work_item.agent_plan.readiness_score).to eq(65)
          expect(work_item.agent_plan.readiness_score_feedback).to be_nil
        end
      end
    end

    context 'when the plan has feedback and only a new score is sent' do
      let(:params) { { readiness_score: 100 } }

      before do
        agent_plan.update!(readiness_score: 80, readiness_score_feedback: 'Looks good')
      end

      it 'applies the score and clears the stale feedback', :aggregate_failures do
        before_update_callback

        expect(work_item.agent_plan.readiness_score).to eq(100)
        expect(work_item.agent_plan.readiness_score_feedback).to be_nil
      end
    end

    context 'when the content is cleared' do
      let(:params) { { content: '' } }

      it 'does not enable AI planning' do
        before_update_callback

        expect(work_item.agent_plan.ai_planning_enabled).to be(false)
      end

      context 'when AI planning was already enabled' do
        before do
          work_item.agent_plan.ai_planning_enabled = true
        end

        it 'keeps AI planning enabled' do
          before_update_callback

          expect(work_item.agent_plan.ai_planning_enabled).to be(true)
        end
      end
    end

    context 'when content param is not present' do
      let(:params) { {} }

      it 'does not change agent plan content' do
        before_update_callback

        expect(work_item.agent_plan.content).to eq('Original content')
      end

      context 'when widget does not exist in type' do
        before do
          allow(callback).to receive(:excluded_in_new_type?).and_return(true)
        end

        it 'destroys the existing agent plan' do
          before_update_callback

          expect(work_item.reload.agent_plan).to be_nil
        end
      end
    end

    context 'when content exceeds maximum length' do
      let(:params) { { content: 'x' * (WorkItems::AgentPlan::CONTENT_LENGTH_MAX + 1) } }

      it 'raises a callback error' do
        expect { before_update_callback }.to raise_error(
          ::Issuable::Callbacks::Base::Error, /is too long/
        )
      end
    end

    context 'when readiness_score param is present' do
      let(:params) { { readiness_score: 65 } }

      it 'updates the readiness score without changing content' do
        before_update_callback

        expect(work_item.agent_plan.readiness_score).to eq(65)
        expect(work_item.agent_plan.content).to eq('Original content')
      end

      context 'when the plan has no content yet' do
        let(:params) { { readiness_score: 30 } }

        before do
          work_item.agent_plan.content = ''
        end

        it 'enables AI planning so the score is visible' do
          expect { before_update_callback }
            .to change { work_item.agent_plan.ai_planning_enabled }.from(false).to(true)
        end
      end

      context 'when the score is out of range' do
        let(:params) { { readiness_score: 150 } }

        it 'raises a callback error' do
          expect { before_update_callback }.to raise_error(::Issuable::Callbacks::Base::Error)
        end
      end
    end

    context 'when content and readiness_score params are both present' do
      let(:params) { { content: 'Updated content', readiness_score: 65 } }

      it 'updates both fields' do
        before_update_callback

        expect(work_item.agent_plan.content).to eq('Updated content')
        expect(work_item.agent_plan.readiness_score).to eq(65)
      end
    end

    context 'when readiness_score_feedback param is present' do
      let(:params) { { readiness_score_feedback: 'Add acceptance criteria.' } }

      it 'updates the feedback without changing content' do
        before_update_callback

        expect(work_item.agent_plan.readiness_score_feedback).to eq('Add acceptance criteria.')
        expect(work_item.agent_plan.content).to eq('Original content')
      end

      context 'when the staged record is saved' do
        let(:params) { { readiness_score_feedback: 'Add **acceptance criteria**.' } }

        # The callback only assigns the raw field; the HTML the read path serves
        # comes from the markdown cache refreshing on save.
        it 'refreshes the cached HTML rendering' do
          before_update_callback

          plan = work_item.agent_plan
          plan.save!

          expect(plan.reload.readiness_score_feedback_html)
            .to match(%r{<strong[^>]*>acceptance criteria</strong>})
        end
      end

      context 'when feedback exceeds the maximum length' do
        let(:params) { { readiness_score_feedback: 'x' * (WorkItems::AgentPlan::CONTENT_LENGTH_MAX + 1) } }

        it 'raises a callback error' do
          expect { before_update_callback }.to raise_error(::Issuable::Callbacks::Base::Error)
        end
      end
    end

    context 'when readiness_score_feedback and content params are both present' do
      let(:params) { { content: 'Updated content', readiness_score_feedback: 'Good plan.' } }

      it 'updates both fields' do
        before_update_callback

        expect(work_item.agent_plan.content).to eq('Updated content')
        expect(work_item.agent_plan.readiness_score_feedback).to eq('Good plan.')
      end
    end

    context 'when readiness_score and readiness_score_feedback params are both present' do
      let(:params) { { readiness_score: 80, readiness_score_feedback: 'Add acceptance criteria.' } }

      # The agent scores and explains in one call, so both attributes must land on
      # the same record: a single save keeps score and feedback from disagreeing.
      it 'stages both attributes on one record for a single save', :aggregate_failures do
        before_update_callback

        plan = work_item.agent_plan

        expect(plan.changed).to include('readiness_score', 'readiness_score_feedback')
        expect(plan.content).to eq('Original content')

        expect { plan.save! }.not_to change { WorkItems::AgentPlan.count }

        plan.reload
        expect(plan.readiness_score).to eq(80)
        expect(plan.readiness_score_feedback).to eq('Add acceptance criteria.')
      end
    end

    shared_examples 'a readiness write gated by workplan on the root ancestor' do |field|
      context 'when the workplan flag is disabled' do
        before do
          stub_feature_flags(workplan: false)
        end

        it 'raises a callback error' do
          expect { before_update_callback }.to raise_error(
            ::Issuable::Callbacks::Base::Error, /#{field} field.*workplan/
          )
        end
      end

      context 'when the workplan flag is enabled only for the project' do
        before do
          stub_feature_flags(workplan: project)
        end

        it 'raises a callback error' do
          expect { before_update_callback }.to raise_error(
            ::Issuable::Callbacks::Base::Error, /#{field} field.*workplan/
          )
        end
      end

      context 'when the workplan flag is enabled only for the root namespace' do
        before do
          stub_feature_flags(workplan: project.root_ancestor)
        end

        it 'stages the write' do
          before_update_callback

          expect(work_item.agent_plan.public_send(field)).to eq(params[field])
        end
      end
    end

    context 'when only readiness_score is written' do
      let(:params) { { readiness_score: 65 } }

      it_behaves_like 'a readiness write gated by workplan on the root ancestor', :readiness_score
    end

    context 'when only readiness_score_feedback is written' do
      let(:params) { { readiness_score_feedback: 'Add acceptance criteria.' } }

      it_behaves_like 'a readiness write gated by workplan on the root ancestor', :readiness_score_feedback
    end

    context 'when user does not have permission' do
      let_it_be(:guest) { create(:user) }

      let(:current_user) { guest }
      let(:params) { { content: 'Updated content' } }

      it_behaves_like 'agent plan is unchanged'
    end

    context 'when user is a guest who authored the work item' do
      let_it_be(:guest) { create(:user, guest_of: project) }
      let_it_be_with_reload(:work_item) { create(:work_item, project: project, author: guest) }

      let(:current_user) { guest }
      let(:params) { { content: 'Updated content' } }

      it_behaves_like 'agent plan is unchanged'
    end
  end

  describe '#after_save_commit' do
    let(:tracking_service) { instance_double(::Gitlab::WorkItems::Instrumentation::TrackingService) }

    before do
      allow(::Gitlab::WorkItems::Instrumentation::TrackingService)
        .to receive_messages(new: tracking_service, current_source: 'api')
      allow(tracking_service).to receive(:execute)
      allow(::Gitlab::WorkItems::Instrumentation::TrackingService).to receive(:track_ai_planning_enable)
      allow(::SystemNoteService).to receive(:change_workplan_note)
    end

    shared_examples 'tracks agent plan event' do |event_const_name|
      it "tracks the #{event_const_name} event with a source dimension", :aggregate_failures do
        callback.after_save_commit

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).to have_received(:new).with(
          work_item: work_item,
          current_user: current_user,
          event: ::Gitlab::WorkItems::Instrumentation::EventActions.const_get(event_const_name, false),
          extra_properties: { source: 'api', work_item_id: work_item.id }
        )
        expect(tracking_service).to have_received(:execute)
      end

      it "adds the Duo workflow id to the #{event_const_name} event" do
        ::Gitlab::ApplicationContext.with_context(duo_workflow_id: '7') { callback.after_save_commit }

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).to have_received(:new).with(
          work_item: work_item,
          current_user: current_user,
          event: ::Gitlab::WorkItems::Instrumentation::EventActions.const_get(event_const_name, false),
          extra_properties: { source: 'api', work_item_id: work_item.id, workflow_id: 7 }
        )
      end
    end

    shared_examples 'does not track agent plan event' do
      it 'does not call TrackingService' do
        callback.after_save_commit

        expect(::Gitlab::WorkItems::Instrumentation::TrackingService).not_to have_received(:new)
      end
    end

    shared_examples 'creates a workplan system note' do |change|
      it "creates a workplan system note for #{change}" do
        callback.after_save_commit

        expect(::SystemNoteService).to have_received(:change_workplan_note)
          .with(work_item, current_user, change)
      end
    end

    shared_examples 'does not create a workplan system note' do
      it 'does not create a workplan system note' do
        callback.after_save_commit

        expect(::SystemNoteService).not_to have_received(:change_workplan_note)
      end
    end

    context 'when before_create added an agent plan' do
      let(:params) { { content: 'New plan content' } }

      before do
        callback.before_create
      end

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_CREATE
      it_behaves_like 'creates a workplan system note', :added
    end

    # Regression: a score-only call persists a row with blank content; the
    # subsequent call that first sets content must still emit CREATE, not UPDATE.
    context 'when a score-only call preceded the first content-setting call' do
      before do
        score_callback = described_class.new(
          issuable: work_item,
          current_user: current_user,
          params: { readiness_score: 50 }
        )
        score_callback.before_create
        work_item.agent_plan.save! # persist the score-only row

        work_item.reload
        callback.before_update
      end

      let(:params) { { content: 'First real content' } }

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_CREATE
      it_behaves_like 'creates a workplan system note', :added
    end

    context 'when before_update updated an existing agent plan content' do
      let(:params) { { content: 'Updated content' } }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content')
        work_item.reload
        callback.before_update
      end

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_UPDATE
      it_behaves_like 'creates a workplan system note', :updated
    end

    context 'when before_update cleared the agent plan content' do
      let(:params) { { content: '' } }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content')
        work_item.reload
        callback.before_update
      end

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_UPDATE
      it_behaves_like 'creates a workplan system note', :removed
    end

    context 'when before_update wrote blank content to a work item without a plan' do
      let(:params) { { content: '' } }

      before do
        callback.before_update
      end

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_CREATE
      it_behaves_like 'does not create a workplan system note'
    end

    context 'when before_update reapplied identical content' do
      let(:params) { { content: 'Original content' } }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content')
        work_item.reload
        callback.before_update
      end

      it_behaves_like 'does not track agent plan event'
      it_behaves_like 'does not create a workplan system note'
    end

    context 'when before_update destroyed the agent plan (widget excluded in new type)' do
      let(:params) { {} }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content')
        work_item.reload
        allow(callback).to receive(:excluded_in_new_type?).and_return(true)
        callback.before_update
      end

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_DESTROY
      it_behaves_like 'does not create a workplan system note'
    end

    context 'when before_update destroyed the agent plan while content was sent' do
      let(:params) { { content: 'Ignored content' } }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content')
        work_item.reload
        allow(callback).to receive(:excluded_in_new_type?).and_return(true)
        callback.before_update
      end

      it_behaves_like 'tracks agent plan event', :AGENT_PLAN_DESTROY
      it_behaves_like 'does not create a workplan system note'
    end

    context 'when before_update is excluded_in_new_type but no agent plan exists' do
      let(:params) { {} }

      before do
        allow(callback).to receive(:excluded_in_new_type?).and_return(true)
        callback.before_update
      end

      it_behaves_like 'does not track agent plan event'
    end

    context 'when no agent plan change occurred' do
      let(:params) { {} }

      before do
        callback.before_update
      end

      it_behaves_like 'does not track agent plan event'
      it_behaves_like 'does not create a workplan system note'
    end

    context 'when only readiness_score_feedback changed (no content change)' do
      let(:params) { { readiness_score_feedback: 'New feedback.' } }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content')
        work_item.reload
        callback.before_update
      end

      it_behaves_like 'does not track agent plan event'
      it_behaves_like 'does not create a workplan system note'
    end
  end

  describe 'readiness score event' do
    let(:score_event) { 'work_item_agent_plan_score_update' }

    def event_properties(**extra)
      {
        category: ::Gitlab::WorkItems::Instrumentation::TrackingService.name,
        user: current_user,
        project: project,
        namespace: project.project_namespace,
        additional_properties: {
          label: work_item.work_item_type.name,
          property: work_item.namespace.user_role(current_user),
          source: 'internal',
          work_item_id: work_item.id
        }.merge(extra)
      }
    end

    def score_event_properties(score, **extra)
      event_properties(value: score, **extra)
    end

    def save_and_commit(callback_method)
      callback.public_send(callback_method)
      work_item.agent_plan.save!
      callback.after_save_commit
    end

    context 'when a score is written to a work item without a plan' do
      let(:params) { { readiness_score: 40 } }

      it 'tracks the score event with the score as value' do
        expect { save_and_commit(:before_create) }
          .to trigger_internal_events(score_event).with(score_event_properties(40))
      end
    end

    context 'when the plan has a score' do
      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content', readiness_score: 30)
        work_item.reload
      end

      context 'when only a new score is written' do
        let(:params) { { readiness_score: 65 } }

        it 'tracks the score event with the score as value' do
          expect { save_and_commit(:before_update) }
            .to trigger_internal_events(score_event).with(score_event_properties(65))
            .and not_trigger_internal_events('work_item_agent_plan_update')
        end

        it 'adds the Duo workflow id' do
          expect do
            ::Gitlab::ApplicationContext.with_context(duo_workflow_id: '7') { save_and_commit(:before_update) }
          end.to trigger_internal_events(score_event).with(score_event_properties(65, workflow_id: 7))
        end
      end

      context 'when a new score is written with feedback' do
        let(:params) { { readiness_score: 80, readiness_score_feedback: 'New feedback.' } }

        it 'tracks the score event once' do
          expect { save_and_commit(:before_update) }
            .to trigger_internal_events(score_event).with(score_event_properties(80)).once
        end
      end

      context 'when new content and a new score are written together' do
        let(:params) { { content: 'Updated content', readiness_score: 65 } }

        it 'tracks the content event and the score event' do
          expect { save_and_commit(:before_update) }
            .to trigger_internal_events(score_event).with(score_event_properties(65))
            .and trigger_internal_events('work_item_agent_plan_update').with(event_properties)
        end
      end

      context 'when new content and the same score are written together' do
        let(:params) { { content: 'Updated content', readiness_score: 30 } }

        it 'tracks the content event and the score event' do
          expect { save_and_commit(:before_update) }
            .to trigger_internal_events(score_event).with(score_event_properties(30))
            .and trigger_internal_events('work_item_agent_plan_update').with(event_properties)
        end
      end

      context 'when new content and a cleared score are written together' do
        let(:params) { { content: 'Updated content', readiness_score: nil } }

        it 'does not track the score event' do
          expect { save_and_commit(:before_update) }.not_to trigger_internal_events(score_event)
        end
      end

      context 'when the same score is written again' do
        let(:params) { { readiness_score: 30 } }

        it 'does not track the score event' do
          expect { save_and_commit(:before_update) }.not_to trigger_internal_events(score_event)
        end
      end

      context 'when the score is cleared' do
        let(:params) { { readiness_score: nil } }

        it 'does not track the score event' do
          expect { save_and_commit(:before_update) }.not_to trigger_internal_events(score_event)
        end
      end

      context 'when only new content is written' do
        let(:params) { { content: 'Updated content' } }

        it 'does not track the score event' do
          expect { save_and_commit(:before_update) }.not_to trigger_internal_events(score_event)
        end
      end
    end
  end

  describe 'AI planning enable event' do
    let(:enable_event) { 'enable_work_item_ai_planning' }

    def save_and_commit(callback_method)
      callback.public_send(callback_method)
      work_item.agent_plan.save!
      callback.after_save_commit
    end

    def enable_event_properties
      {
        category: ::Gitlab::WorkItems::Instrumentation::TrackingService.name,
        user: current_user,
        project: project,
        namespace: project.project_namespace,
        additional_properties: {
          label: 'plan_write',
          property: work_item.namespace.user_role(current_user),
          source: 'internal',
          work_item_id: work_item.id
        }
      }
    end

    context 'when content is written to a work item without a plan' do
      let(:params) { { content: 'New plan content' } }

      it 'tracks the AI planning enable event' do
        expect { save_and_commit(:before_create) }
          .to trigger_internal_events(enable_event).with(enable_event_properties)
      end
    end

    context 'when only a score is written to a plan without AI planning' do
      let(:params) { { readiness_score: 40 } }

      before do
        create(:work_item_agent_plan, work_item: work_item, ai_planning_enabled: false)
        work_item.reload
      end

      it 'tracks the AI planning enable event' do
        expect { save_and_commit(:before_update) }
          .to trigger_internal_events(enable_event).with(enable_event_properties)
      end
    end

    context 'when AI planning is already enabled' do
      let(:params) { { content: 'Updated content' } }

      before do
        create(:work_item_agent_plan, work_item: work_item, content: 'Original content', ai_planning_enabled: true)
        work_item.reload
      end

      it 'does not track the AI planning enable event' do
        expect { save_and_commit(:before_update) }.not_to trigger_internal_events(enable_event)
      end
    end

    context 'when the write leaves nothing to render' do
      let(:params) { { readiness_score_feedback: 'Add acceptance criteria.' } }

      it 'does not track the AI planning enable event' do
        expect { save_and_commit(:before_create) }.not_to trigger_internal_events(enable_event)
      end
    end
  end
end
