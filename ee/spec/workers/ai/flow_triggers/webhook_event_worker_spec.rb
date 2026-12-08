# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::WebhookEventWorker, feature_category: :dap_triggers do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }

  let(:hook_scope) { 'merge_request_hooks' }
  let(:params) { {} }
  # What Sidekiq gives the job: string keys and JSON types only.
  let(:data) { Gitlab::Json::SafeParser.parse(merge_request.to_hook_data(user, action: 'open').to_json) }
  let(:event_trigger_service) { instance_double(::Ai::FlowTriggers::EventTriggerService, execute: nil) }
  let(:worker) { described_class.new }

  subject(:perform) { worker.perform(project.id, user.id, hook_scope, data, params) }

  before do
    allow(::Ai::FlowTriggers::EventTriggerService).to receive(:new).and_return(event_trigger_service)
  end

  shared_examples 'does not run flow triggers' do
    it 'does not call EventTriggerService' do
      perform

      expect(::Ai::FlowTriggers::EventTriggerService).not_to have_received(:new)
    end
  end

  shared_examples 'skips flow triggers and logs' do |message|
    it 'logs the reason and does not call EventTriggerService' do
      expect(worker.logger).to receive(:info).with(hash_including(
        'message' => message,
        'reason' => :non_human_trigger_not_permitted,
        'gitlab_composite_actor_id' => params['gitlab_composite_actor_id'],
        Labkit::Fields::DUO_WORKFLOW_ID => params['gitlab_duo_workflow_id']
      ))

      perform

      expect(::Ai::FlowTriggers::EventTriggerService).not_to have_received(:new)
    end
  end

  it 'has the expected worker attributes' do
    expect(described_class.get_feature_category).to eq(:dap_triggers)
    expect(described_class.get_data_consistency_per_database.values.uniq).to eq([:sticky])
    expect(described_class.get_urgency).to eq(:low)
    expect(described_class.idempotent?).to be(false)
    expect(described_class.skip_composite_identity_passthrough?).to be(true)
    expect(described_class.loggable_arguments).to eq([2])
  end

  describe '#perform' do
    let!(:flow_trigger) do
      create(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[hook_scope.to_sym]])
    end

    where(:scope) { ::Ai::FlowTrigger::WEBHOOK_EVENT_TYPES.map(&:to_s) }

    with_them do
      let(:hook_scope) { scope }

      it 'calls EventTriggerService with the symbolized payload' do
        perform

        expect(::Ai::FlowTriggers::EventTriggerService).to have_received(:new).with(
          project: project,
          current_user: user,
          event: scope.to_sym,
          data: data.deep_symbolize_keys,
          parent_workflow: nil
        )
        expect(event_trigger_service).to have_received(:execute)
      end
    end

    context 'when the hook scope is not a webhook event type' do
      let(:hook_scope) { 'pipeline_hooks' }

      it_behaves_like 'does not run flow triggers'
    end

    context 'when the project does not exist' do
      subject(:perform) { worker.perform(non_existing_record_id, user.id, hook_scope, data, params) }

      it_behaves_like 'does not run flow triggers'
    end

    context 'when the user does not exist' do
      subject(:perform) { worker.perform(project.id, non_existing_record_id, hook_scope, data, params) }

      it_behaves_like 'does not run flow triggers'
    end

    context 'when ai_flow_trigger_webhook_events is disabled' do
      before do
        stub_feature_flags(ai_flow_trigger_webhook_events: false)
      end

      it_behaves_like 'does not run flow triggers'
    end

    context 'when no flow trigger is registered for the hook scope' do
      let!(:flow_trigger) do
        create(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:issue_hooks]])
      end

      it_behaves_like 'does not run flow triggers'
    end

    context 'when the flow trigger for the hook scope is inactive' do
      let!(:flow_trigger) do
        create(:ai_flow_trigger, project: project, active: false,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[hook_scope.to_sym]])
      end

      it_behaves_like 'does not run flow triggers'
    end

    context 'when the event was caused by a flow' do
      let_it_be(:flow_service_account) { create(:user, :service_account, composite_identity_enforced: true) }
      let_it_be(:parent_workflow) { create(:duo_workflows_workflow, project: project, user: user) }

      let(:workflow_id) { parent_workflow.id }
      let(:params) do
        { 'gitlab_composite_actor_id' => flow_service_account.id, 'gitlab_duo_workflow_id' => workflow_id }
      end

      context 'when ai_flow_trigger_chaining is disabled' do
        before do
          stub_feature_flags(ai_flow_trigger_chaining: false)
        end

        it_behaves_like 'skips flow triggers and logs', 'Event caused by a flow, skipping flow triggers.'
      end

      context 'when ai_flow_trigger_chaining is enabled' do
        before do
          stub_feature_flags(ai_flow_trigger_chaining: project.root_ancestor)
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, parent_workflow).and_return(true)
        end

        it 'passes the authorized parent workflow to EventTriggerService' do
          perform

          expect(::Ai::FlowTriggers::EventTriggerService).to have_received(:new)
            .with(hash_including(parent_workflow: parent_workflow))
        end

        context 'when the event has no workflow id' do
          let(:workflow_id) { nil }

          it_behaves_like 'skips flow triggers and logs',
            'Event caused by a flow without an authorized parent workflow, skipping flow triggers.'
        end

        context 'when the workflow does not exist' do
          let(:workflow_id) { non_existing_record_id }

          it_behaves_like 'skips flow triggers and logs',
            'Event caused by a flow without an authorized parent workflow, skipping flow triggers.'
        end

        context 'when the user may not update the workflow' do
          let(:workflow_id) { create(:duo_workflows_workflow, project: project).id }

          it_behaves_like 'skips flow triggers and logs',
            'Event caused by a flow without an authorized parent workflow, skipping flow triggers.'
        end
      end
    end
  end
end
