# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Decisions::UpdateDescriptionWorker, feature_category: :team_planning do
  include ExclusiveLeaseHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be_with_reload(:work_item) { create(:work_item, project: project, description: 'Use the old backend') }
  let_it_be_with_reload(:decision) { create(:work_item_decision, :resolved, work_item: work_item) }

  let(:event) { WorkItems::DecisionResolvedEvent.build(decision: decision, current_user: user) }
  let(:lease_key) { "work_items:decisions:update_description:#{work_item.id}" }

  it_behaves_like 'subscribes to event'

  it 'limits retries because each one calls the AI gateway' do
    expect(described_class.get_sidekiq_options['retry']).to eq(3)
  end

  it 'updates the description as the resolving user', :aggregate_failures do
    completion = instance_double(Gitlab::Llm::AiGateway::Completions::UpdateDescriptionFromDecision)
    ai_message = instance_double(Gitlab::Llm::AiMessage, content: 'Use PostgreSQL')
    stub_licensed_features(ai_workflows: true)
    allow(Ai::DuoAgentPlatform).to receive(:available?).and_return(true)
    allow(Gitlab::Llm::AiGateway::Completions::UpdateDescriptionFromDecision).to receive(:new).and_return(completion)
    allow(completion).to receive(:execute).and_return({ ai_message: ai_message })

    perform_event

    expect(work_item.reload).to have_attributes(description: 'Use PostgreSQL', last_edited_by: user)
  end

  it 'does not call the AI gateway again for an applied decision', :aggregate_failures do
    completion = instance_double(Gitlab::Llm::AiGateway::Completions::UpdateDescriptionFromDecision)
    ai_message = instance_double(Gitlab::Llm::AiMessage, content: 'Use PostgreSQL')
    stub_licensed_features(ai_workflows: true)
    allow(Ai::DuoAgentPlatform).to receive(:available?).and_return(true)
    allow(Gitlab::Llm::AiGateway::Completions::UpdateDescriptionFromDecision).to receive(:new).and_return(completion)
    allow(completion).to receive(:execute).and_return({ ai_message: ai_message })

    perform_event

    expect { perform_event }.not_to change { work_item.description_versions.count }
    expect(completion).to have_received(:execute).once
  end

  context 'with a stubbed service' do
    let(:service) { instance_double(WorkItems::UpdateDescriptionFromDecisionService) }
    let(:service_response) { ServiceResponse.success }

    before do
      allow(WorkItems::UpdateDescriptionFromDecisionService)
        .to receive(:new).with(decision: decision, current_user: user).and_return(service)
      allow(service).to receive(:execute).and_return(service_response)
    end

    it 'runs the service while holding the lease for the work item' do
      expect_to_obtain_exclusive_lease(lease_key, timeout: 5.minutes)

      perform_event

      expect(service).to have_received(:execute)
    end

    context 'when the AI gateway timeout is raised' do
      before do
        stub_application_setting(ai_gateway_timeout_seconds: 600)
      end

      it 'holds the lease long enough for every attempt' do
        expect_to_obtain_exclusive_lease(lease_key, timeout: 21.minutes)

        perform_event

        expect(service).to have_received(:execute)
      end
    end

    context 'when another update holds the lease for the work item' do
      before do
        stub_exclusive_lease_taken(lease_key, timeout: 5.minutes)
      end

      it 'reschedules without running the service', :aggregate_failures do
        expect(described_class).to receive(:perform_in)
          .with(described_class::LOCKED_RETRY_DELAY, event.class.name, event.data_hash)

        perform_event

        expect(service).not_to have_received(:execute)
      end
    end

    context 'when the work item stays stale' do
      let(:service_response) { ServiceResponse.error(message: 'Stale work item', reason: :stale_work_item) }

      it 'raises so Sidekiq retries' do
        expect { perform_event }.to raise_error(described_class::StaleWorkItemError)
      end
    end

    context 'when the service returns another error' do
      let(:service_response) { ServiceResponse.error(message: 'Not allowed') }

      it 'logs the reason without raising', :aggregate_failures do
        worker = described_class.new
        expect(worker).to receive(:log_extra_metadata_on_done).with(:update_description_error, 'Not allowed')

        expect { worker.perform(event.class.name, event.data) }.not_to raise_error
      end
    end

    context 'when the work item was deleted during the update' do
      before do
        allow(service).to receive(:execute) do
          WorkItem.id_in(work_item.id).delete_all
          raise ActiveRecord::RecordNotFound
        end
      end

      it 'does not raise' do
        expect { perform_event }.not_to raise_error
      end
    end

    context 'when RecordNotFound is raised while the work item still exists' do
      before do
        allow(service).to receive(:execute).and_raise(ActiveRecord::RecordNotFound)
      end

      it 'raises' do
        expect { perform_event }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context 'when the decision no longer exists' do
      before do
        decision.destroy!
      end

      it 'does nothing' do
        perform_event

        expect(WorkItems::UpdateDescriptionFromDecisionService).not_to have_received(:new)
      end
    end

    context 'when the event has no user' do
      let(:event) { WorkItems::DecisionResolvedEvent.build(decision: decision, current_user: nil) }

      it 'does nothing' do
        perform_event

        expect(WorkItems::UpdateDescriptionFromDecisionService).not_to have_received(:new)
      end
    end
  end

  def perform_event
    consume_event(subscriber: described_class, event: event)
  end
end
