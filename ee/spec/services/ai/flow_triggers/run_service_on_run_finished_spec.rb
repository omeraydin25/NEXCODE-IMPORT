# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::RunService, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:author) { create(:user, maintainer_of: project) }
  let_it_be(:consumer) { create(:ai_catalog_item_consumer, :child_item_consumer, project: project) }
  let_it_be(:flow_trigger) do
    create(:ai_flow_trigger, :for_catalog_consumer, project: project, ai_catalog_item_consumer: consumer)
  end

  let(:recorded) { [] }
  let(:hook) do
    ->(project:, resource:, response:, workflow:) do
      recorded << { project: project, resource: resource, response: response, workflow: workflow }
    end
  end

  let(:flow) { ::Ai::Catalog::FoundationalFlow.bl_security_experimental }
  let(:resource) { create(:merge_request, source_project: project) }
  let(:params) { { input: 'Scan this', event: :merge_request } }

  subject(:service) do
    described_class.new(project: project, current_user: author, resource: resource, flow_trigger: flow_trigger)
  end

  # FoundationalFlow instances are shared, and RunService resolves one by reference, not from an object.
  before do
    allow(service).to receive(:foundational_flow).and_return(flow)
    allow(flow).to receive(:on_run_finished).and_return(hook)
    allow(service).to receive_messages(validation_error: nil, start_catalog_workflow: [ServiceResponse.success, nil],
      skip_progress_note?: true)
  end

  describe 'the on_run_finished hook' do
    it 'receives the run result and the session', :aggregate_failures do
      workflow = instance_double(::Ai::DuoWorkflows::Workflow)
      allow(service).to receive(:start_catalog_workflow).and_return([ServiceResponse.success, workflow])

      response = service.execute(params)

      expect(recorded).to contain_exactly(
        project: project, resource: resource, response: response, workflow: workflow
      )
    end

    context 'when the run is refused before it starts' do
      let(:refusal) { ServiceResponse.error(message: 'refused', reason: :run_not_eligible) }

      before do
        allow(service).to receive(:validation_error).and_return(refusal)
      end

      it 'passes the refusal to the hook with no session', :aggregate_failures do
        expect(service.execute(params)).to eq(refusal)
        expect(recorded).to contain_exactly(
          project: project, resource: resource, response: refusal, workflow: nil
        )
      end
    end

    context 'when the flow has no goal template for the event' do
      before do
        allow(service).to receive(:start_catalog_workflow)
          .and_raise(::Ai::Catalog::GoalTemplates::Base::UnsupportedEventError, 'unsupported')
      end

      it 'passes the failure to the hook with no session', :aggregate_failures do
        response = service.execute(params)

        expect(response).to be_error
        expect(recorded).to contain_exactly(
          project: project, resource: resource, response: response, workflow: nil
        )
      end
    end

    context 'when the trigger has no foundational flow' do
      before do
        allow(service).to receive(:foundational_flow).and_return(nil)
      end

      it 'returns the run result without calling the hook', :aggregate_failures do
        expect(service.execute(params)).to be_success
        expect(recorded).to be_empty
      end
    end

    context 'when the hook raises' do
      let(:hook) { ->(**) { raise StandardError, 'boom' } }

      before do
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'tracks the error and returns the run result', :aggregate_failures do
        expect(service.execute(params)).to be_success

        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
          an_instance_of(StandardError).and(having_attributes(message: 'boom')),
          hash_including(flow_trigger_id: flow_trigger.id, flow: flow.foundational_flow_reference)
        )
      end
    end
  end
end
