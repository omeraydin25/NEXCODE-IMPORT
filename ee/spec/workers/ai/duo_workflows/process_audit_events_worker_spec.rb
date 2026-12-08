# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ProcessAuditEventsWorker, feature_category: :audit_events do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

  let(:event_id_one) { SecureRandom.uuid }
  let(:event_id_two) { SecureRandom.uuid }
  let(:event_time_one) { DateTime.parse('2026-01-01T00:00:00Z') }
  let(:event_time_two) { DateTime.parse('2026-01-01T00:00:01Z') }

  let(:serialized_events) do
    [
      {
        'cloud_event_id' => event_id_one,
        'event_name' => 'ai_llm_input_sent',
        'created_at' => event_time_one.iso8601,
        'author_id' => user.id,
        'project_id' => project.id,
        'namespace_id' => nil,
        'ip_address' => nil,
        'workflow_id' => workflow.id,
        'details' => { 'model' => 'claude-3' }
      },
      {
        'cloud_event_id' => event_id_two,
        'event_name' => 'ai_llm_response_received',
        'created_at' => event_time_two.iso8601,
        'author_id' => user.id,
        'project_id' => project.id,
        'namespace_id' => nil,
        'ip_address' => nil,
        'workflow_id' => workflow.id,
        'details' => {}
      }
    ]
  end

  subject(:worker) { described_class.new }

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [serialized_events] }

    before do
      # Storage is opt-in, so enable it here; otherwise the worker returns early
      # and the idempotency check no longer exercises the dedup path.
      project.project_setting.update!(ai_audit_events_storage_enabled: true)
    end
  end

  describe 'worker attributes' do
    it 'is tagged as a ClickHouse worker' do
      expect(described_class.get_tags).to include(:clickhouse)
    end

    it 'does not include ClickHouseWorker, so paused jobs never park in SharedState', :aggregate_failures do
      expect(described_class).not_to respond_to(:register_click_house_worker?)
      expect(described_class.get_pause_control).to be_nil
    end

    it 'declares external dependencies, since inserts go to ClickHouse' do
      expect(described_class.worker_has_external_dependencies?).to be(true)
    end
  end

  describe 'retry policy' do
    it 'retries three times, at 30, 60 and 120 seconds, and never parks jobs in the dead set', :aggregate_failures do
      expect(described_class.get_sidekiq_options['retry']).to eq(3)
      expect(described_class.get_sidekiq_options['dead']).to be(false)

      retry_in = described_class.sidekiq_retry_in_block
      expect([0, 1, 2].map { |count| retry_in.call(count, StandardError.new) }).to eq([30, 60, 120])
      expect(retry_in.call(7, StandardError.new)).to eq(120)
    end
  end

  describe '.sidekiq_retries_exhausted' do
    let(:exception) { ClickHouse::Client::DatabaseError.new('insert failed') }

    def run_exhausted(args)
      described_class.sidekiq_retries_exhausted_block.call({ 'args' => args }, exception)
    end

    it 'logs the dropped event count and increments DROPPED_COUNTER', :aggregate_failures do
      expect(Gitlab::AppLogger).to receive(:error).with(hash_including(
        ::Labkit::Fields::CLASS_NAME => described_class.name,
        ::Labkit::Fields::LOG_MESSAGE => 'AI audit events dropped: retries exhausted',
        ::Labkit::Fields::ERROR_TYPE => 'ClickHouse::Client::DatabaseError',
        event_count: 2,
        store_only: false
      ))
      expect(::Ai::DuoWorkflows::IngestAuditEventsService::DROPPED_COUNTER)
        .to receive(:increment).with({ reason: :retries_exhausted }, 2)

      run_exhausted([serialized_events])
    end

    it 'counts a store-only job under its own reason, since its batch was streamed and logged',
      :aggregate_failures do
      expect(Gitlab::AppLogger).to receive(:error).with(hash_including(event_count: 2, store_only: true))
      expect(::Ai::DuoWorkflows::IngestAuditEventsService::DROPPED_COUNTER)
        .to receive(:increment).with({ reason: :store_retries_exhausted }, 2)

      run_exhausted([serialized_events, { 'store_only' => true }])
    end

    it 'counts the events in a compressed payload' do
      job = { 'args' => [serialized_events] }
      ::Gitlab::SidekiqMiddleware::SizeLimiter::Compressor.compress(job, Sidekiq.dump_json(job['args']))

      expect(::Ai::DuoWorkflows::IngestAuditEventsService::DROPPED_COUNTER)
        .to receive(:increment).with({ reason: :retries_exhausted }, 2)

      described_class.sidekiq_retries_exhausted_block.call(job, exception)
    end

    context 'when Sidekiq passes no exception' do
      let(:exception) { nil }

      it 'logs the drop without an error class' do
        expect(Gitlab::AppLogger).to receive(:error)
          .with(hash_including(::Labkit::Fields::ERROR_TYPE => nil, event_count: 2))

        run_exhausted([serialized_events])
      end
    end
  end

  describe '#perform' do
    it 'passes the deserialized events to the write service' do
      service = instance_double(::AuditEvents::AiAuditEvents::WriteService)

      expect(::AuditEvents::AiAuditEvents::WriteService).to receive(:new) do |audit_events|
        expect(audit_events).to all(be_a(::AuditEvents::AiAuditEvent))
        expect(audit_events.map(&:cloud_event_id)).to eq([event_id_one, event_id_two])

        service
      end
      expect(service).to receive(:execute)

      worker.perform(serialized_events)
    end

    it 'logs the event count and store_only on the job', :aggregate_failures do
      allow(::AuditEvents::AiAuditEvents::WriteService).to receive(:new)
        .and_return(instance_double(::AuditEvents::AiAuditEvents::WriteService, execute: nil))

      expect(worker).to receive(:log_extra_metadata_on_done).with(:ai_audit_events_count, 2)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:store_only, false)

      worker.perform(serialized_events)
    end

    it 'passes store_only through to the write service and opts into streaming on a store failure' do
      expect(::AuditEvents::AiAuditEvents::WriteService).to receive(:new)
        .with([kind_of(::AuditEvents::AiAuditEvent)] * 2, store_only: true, continue_on_store_error: true,
          direct_clickhouse_insert: true)
        .and_return(instance_double(::AuditEvents::AiAuditEvents::WriteService, execute: nil))

      worker.perform(serialized_events, { 'store_only' => true })
    end

    context 'when the store fails' do
      let(:service) { instance_double(::AuditEvents::AiAuditEvents::WriteService) }
      let(:store_error) do
        ::AuditEvents::AiAuditEvents::WriteService::StoreError
          .new(ClickHouse::Client::DatabaseError.new('insert failed'))
      end

      before do
        allow(::AuditEvents::AiAuditEvents::WriteService).to receive(:new).and_return(service)
        allow(service).to receive(:execute).and_raise(store_error)
      end

      it 'schedules a store-only retry instead of failing the job, so nothing is streamed or logged twice',
        :aggregate_failures do
        allow(worker).to receive(:log_extra_metadata_on_done).and_call_original
        expect(worker).to receive(:log_extra_metadata_on_done)
          .with(:store_error_class, 'ClickHouse::Client::DatabaseError')
        expect(described_class).to receive(:perform_in).with(30, serialized_events, { 'store_only' => true })

        expect { worker.perform(serialized_events) }.not_to raise_error
      end

      it 'lets a store-only job fail with the store error itself, so Sidekiq retries the store alone' do
        expect(described_class).not_to receive(:perform_in)

        expect { worker.perform(serialized_events, { 'store_only' => true }) }
          .to raise_error(ClickHouse::Client::DatabaseError, 'insert failed')
      end

      context 'when the circuit is open' do
        let(:store_error) do
          ::AuditEvents::AiAuditEvents::WriteService::StoreError
            .new(Circuitbox::OpenCircuitError.new('ai_audit_events_clickhouse_insert'))
        end

        it 'fails a store-only job with a RetryError, so Sentry skips the expected retries' do
          expect { worker.perform(serialized_events, { 'store_only' => true }) }
            .to raise_error(::Gitlab::SidekiqMiddleware::RetryError, /Circuitbox::OpenCircuitError/)
        end
      end

      context 'when every insert slot is taken' do
        let(:store_error) do
          ::AuditEvents::AiAuditEvents::WriteService::StoreError
            .new(::AuditEvents::AiAuditEvents::ClickHouseIngest::ThrottledError.new('insert slots taken'))
        end

        it 'fails a store-only job with a RetryError, so Sentry skips the expected retries' do
          expect { worker.perform(serialized_events, { 'store_only' => true }) }
            .to raise_error(::Gitlab::SidekiqMiddleware::RetryError, /ThrottledError/)
        end
      end
    end

    it 'fails the whole job on any other error, so streaming and logging are retried with it' do
      service = instance_double(::AuditEvents::AiAuditEvents::WriteService)
      allow(::AuditEvents::AiAuditEvents::WriteService).to receive(:new).and_return(service)
      allow(service).to receive(:execute).and_raise(Redis::CannotConnectError, 'streaming enqueue failed')
      expect(described_class).not_to receive(:perform_in)

      expect { worker.perform(serialized_events) }.to raise_error(Redis::CannotConnectError)
    end

    it 'persists records to Postgres when ClickHouse is not globally enabled for analytics' do
      allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
      project.project_setting.update!(ai_audit_events_storage_enabled: true)

      expect { worker.perform(serialized_events) }
        .to change { ::AuditEvents::AiAuditEvent.count }.by(2)
    end

    context 'when serialized_events is blank' do
      it 'does not call the write service' do
        expect(::AuditEvents::AiAuditEvents::WriteService).not_to receive(:new)

        worker.perform([])
        worker.perform(nil)
      end
    end
  end
end
