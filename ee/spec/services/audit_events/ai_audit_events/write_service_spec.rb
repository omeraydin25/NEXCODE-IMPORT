# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::AiAuditEvents::WriteService, :clean_gitlab_redis_rate_limiting,
  feature_category: :audit_events do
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

  def execute_service(events, **options)
    audit_events = events&.map { |attrs| ::AuditEvents::AiAuditEvent.new(attrs) }

    described_class.new(audit_events, **options).execute
  end

  describe '#execute' do
    context 'when ClickHouse is not globally enabled for analytics' do
      before do
        allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
        project.project_setting.update!(ai_audit_events_storage_enabled: true)
      end

      context 'when the PostgreSQL insert fails' do
        before do
          allow(::AuditEvents::AiAuditEvent).to receive(:bulk_insert!)
            .and_raise(ActiveRecord::StatementInvalid, 'database unavailable')
        end

        it 'raises the error before streaming or logging by default', :aggregate_failures do
          expect(::AuditEvents::AiAuditEvents::Streamer).not_to receive(:stream)
          expect(Gitlab::AuditJsonLogger).not_to receive(:build)

          expect { execute_service(serialized_events) }
            .to raise_error(ActiveRecord::StatementInvalid, 'database unavailable')
        end

        it 'with continue_on_store_error, streams and logs the batch, then raises StoreError', :aggregate_failures do
          expect(::AuditEvents::AiAuditEvents::Streamer).to receive(:stream)
            .with([kind_of(::AuditEvents::AiAuditEvent)] * 2)
          expect(Gitlab::AuditJsonLogger).to receive(:build).and_call_original

          expect { execute_service(serialized_events, continue_on_store_error: true) }
            .to raise_error(described_class::StoreError, 'ActiveRecord::StatementInvalid: database unavailable')
        end
      end

      it 'persists records to Postgres' do
        expect { execute_service(serialized_events) }
          .to change { ::AuditEvents::AiAuditEvent.count }.by(2)

        persisted = ::AuditEvents::AiAuditEvent.where(cloud_event_id: [event_id_one, event_id_two])
        expect(persisted.pluck(:cloud_event_id)).to contain_exactly(event_id_one, event_id_two)
        expect(persisted.pluck(:event_name))
          .to contain_exactly('ai_llm_input_sent', 'ai_llm_response_received')
        expect(persisted.pluck(:workflow_id).uniq).to eq([workflow.id])
        expect(persisted.pluck(:author_id).uniq).to eq([user.id])
      end

      it 'deduplicates retried batches via the unique index' do
        execute_service(serialized_events)

        expect { execute_service(serialized_events) }
          .not_to change { ::AuditEvents::AiAuditEvent.count }
      end

      it 'increments STORED_COUNTER with store: :postgresql by the event count' do
        expect(described_class::STORED_COUNTER)
          .to receive(:increment).with({ store: :postgresql }, 2)

        execute_service(serialized_events)
      end

      it 'increments PG_FALLBACK_COUNTER by the event count' do
        allow(described_class::STORED_COUNTER).to receive(:increment)

        expect(described_class::PG_FALLBACK_COUNTER)
          .to receive(:increment).with({}, 2)

        execute_service(serialized_events)
      end

      it 'does not increment BUFFERED_COUNTER' do
        allow(described_class::STORED_COUNTER).to receive(:increment)

        expect(described_class::BUFFERED_COUNTER).not_to receive(:increment)

        execute_service(serialized_events)
      end
    end

    context 'when ClickHouse is globally enabled for analytics' do
      before do
        allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(true)
        project.project_setting.update!(ai_audit_events_storage_enabled: true)
      end

      def execute_service(events, **options)
        super(events, direct_clickhouse_insert: true, **options)
      end

      context 'when ai_audit_events_direct_clickhouse_insert is disabled' do
        before do
          stub_feature_flags(ai_audit_events_direct_clickhouse_insert: false)
        end

        it 'buffers records to ClickHouse and does not insert into Postgres' do
          expect(ClickHouse::WriteBuffer).to receive(:add).with('ai_audit_events', anything).twice
          expect { execute_service(serialized_events) }.not_to change { ::AuditEvents::AiAuditEvent.count }
        end

        it 'increments BUFFERED_COUNTER by the actual buffered count, not the total event count',
          :clean_gitlab_redis_shared_state do
          # store_to_clickhouse returns false for an invalid record, so only the valid
          # event is buffered and counted.
          serialized_events.last['workflow_id'] = nil

          expect(described_class::BUFFERED_COUNTER).to receive(:increment).with({}, 1)

          execute_service(serialized_events)
        end

        it 'increments BUFFERED_COUNTER by the full event count when all records buffer successfully' do
          allow(ClickHouse::WriteBuffer).to receive(:add).and_return('OK')

          expect(described_class::BUFFERED_COUNTER).to receive(:increment).with({}, 2)

          execute_service(serialized_events)
        end

        it 'does not increment STORED_COUNTER or PG_FALLBACK_COUNTER' do
          allow(ClickHouse::WriteBuffer).to receive(:add).and_return('OK')
          allow(described_class::BUFFERED_COUNTER).to receive(:increment)

          expect(described_class::STORED_COUNTER).not_to receive(:increment)
          expect(described_class::PG_FALLBACK_COUNTER).not_to receive(:increment)

          execute_service(serialized_events)
        end

        context 'when the write buffer is unreachable' do
          before do
            allow(ClickHouse::WriteBuffer).to receive(:add).and_raise(Redis::CannotConnectError, 'connection refused')
          end

          it 'raises the error before streaming or logging by default', :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::Streamer).not_to receive(:stream)
            expect(Gitlab::AuditJsonLogger).not_to receive(:build)

            expect { execute_service(serialized_events) }
              .to raise_error(Redis::CannotConnectError, 'connection refused')
          end

          it 'with continue_on_store_error, streams and logs, then raises StoreError', :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::Streamer).to receive(:stream)
              .with([kind_of(::AuditEvents::AiAuditEvent)] * 2)
            expect(Gitlab::AuditJsonLogger).to receive(:build).and_call_original

            expect { execute_service(serialized_events, continue_on_store_error: true) }
              .to raise_error(described_class::StoreError, 'Redis::CannotConnectError: connection refused')
          end
        end
      end

      context 'when ai_audit_events_direct_clickhouse_insert is enabled' do
        before do
          allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse).and_return(2)
        end

        context 'when the caller does not opt in to direct inserts' do
          it 'buffers records and never inserts directly', :aggregate_failures, :clean_gitlab_redis_shared_state do
            expect(::AuditEvents::AiAuditEvents::ClickHouseIngest).not_to receive(:insert)
            expect(ClickHouse::WriteBuffer).to receive(:add).with('ai_audit_events', anything).twice.and_call_original
            expect(described_class::BUFFERED_COUNTER).to receive(:increment).with({}, 2)

            described_class.new(serialized_events.map { |attrs| ::AuditEvents::AiAuditEvent.new(attrs) }).execute
          end
        end

        it 'inserts the batch into ClickHouse once and never touches the write buffer', :aggregate_failures do
          expect(ClickHouse::WriteBuffer).not_to receive(:add)
          expect(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse)
            .with([kind_of(::AuditEvents::AiAuditEvent)] * 2).once.and_return(2)

          expect { execute_service(serialized_events) }.not_to change { ::AuditEvents::AiAuditEvent.count }
        end

        it 'increments STORED_COUNTER with store: :clickhouse by the inserted count', :aggregate_failures do
          expect(described_class::STORED_COUNTER).to receive(:increment).with({ store: :clickhouse }, 2)
          expect(described_class::BUFFERED_COUNTER).not_to receive(:increment)
          expect(described_class::PG_FALLBACK_COUNTER).not_to receive(:increment)

          execute_service(serialized_events)
        end

        it 'checks the flag with the per-job request actor, so it can roll out by percentage of jobs' do
          allow(Feature).to receive(:enabled?).and_call_original
          expect(Feature).to receive(:enabled?)
            .with(:ai_audit_events_direct_clickhouse_insert, Feature.current_request).and_call_original

          execute_service(serialized_events)
        end

        it 'inserts through ClickHouseIngest, which wraps the insert in the circuit breaker' do
          expect(::AuditEvents::AiAuditEvents::ClickHouseIngest).to receive(:insert)
            .with([kind_of(::AuditEvents::AiAuditEvent)] * 2).once.and_return(2)

          execute_service(serialized_events)
        end

        it 'with continue_on_store_error, streams and logs the batch, then raises StoreError for an open circuit',
          :aggregate_failures do
          allow(::AuditEvents::AiAuditEvents::ClickHouseIngest).to receive(:insert)
            .and_raise(Circuitbox::OpenCircuitError.new('ai_audit_events_clickhouse_insert'))

          expect(::AuditEvents::AiAuditEvents::Streamer).to receive(:stream)
          expect(Gitlab::AuditJsonLogger).to receive(:build).and_call_original

          expect { execute_service(serialized_events, continue_on_store_error: true) }
            .to raise_error(described_class::StoreError, /Circuitbox::OpenCircuitError/)
        end

        context 'when the ClickHouse insert fails' do
          before do
            allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse)
              .and_raise(ClickHouse::Client::DatabaseError, 'insert failed')
          end

          it 'raises the error before streaming or logging by default, as other callers expect',
            :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::Streamer).not_to receive(:stream)
            expect(Gitlab::AuditJsonLogger).not_to receive(:build)

            expect { execute_service(serialized_events) }
              .to raise_error(ClickHouse::Client::DatabaseError, 'insert failed')
          end

          it 'with continue_on_store_error, streams and logs, then raises StoreError with no PostgreSQL insert',
            :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::Streamer).to receive(:stream)
              .with([kind_of(::AuditEvents::AiAuditEvent)] * 2)
            expect(Gitlab::AuditJsonLogger).to receive(:build).and_call_original
            expect(::AuditEvents::AiAuditEvent).not_to receive(:bulk_insert!)

            expect { execute_service(serialized_events, continue_on_store_error: true) }
              .to raise_error(described_class::StoreError, 'ClickHouse::Client::DatabaseError: insert failed')
          end
        end

        context 'when the insert raises an error outside ClickHouseIngest::INSERT_ERRORS' do
          before do
            allow(::AuditEvents::AiAuditEvent).to receive(:bulk_store_to_clickhouse)
              .and_raise(Zlib::DataError, 'incorrect header check')
          end

          it 'raises the error before streaming or logging by default', :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::Streamer).not_to receive(:stream)
            expect(Gitlab::AuditJsonLogger).not_to receive(:build)

            expect { execute_service(serialized_events) }
              .to raise_error(Zlib::DataError, 'incorrect header check')
          end

          it 'with continue_on_store_error, streams and logs, then raises StoreError', :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::Streamer).to receive(:stream)
              .with([kind_of(::AuditEvents::AiAuditEvent)] * 2)
            expect(Gitlab::AuditJsonLogger).to receive(:build).and_call_original

            expect { execute_service(serialized_events, continue_on_store_error: true) }
              .to raise_error(described_class::StoreError, 'Zlib::DataError: incorrect header check')
          end
        end

        context 'with store_only: true' do
          it 'inserts without streaming or logging', :aggregate_failures do
            expect(::AuditEvents::AiAuditEvents::ClickHouseIngest).to receive(:insert).once.and_return(2)
            expect(::AuditEvents::AiAuditEvents::Streamer).not_to receive(:stream)
            expect(Gitlab::AuditJsonLogger).not_to receive(:build)

            execute_service(serialized_events, store_only: true)
          end

          it 'raises StoreError wrapping the ClickHouse error' do
            allow(::AuditEvents::AiAuditEvents::ClickHouseIngest).to receive(:insert)
              .and_raise(ClickHouse::Client::DatabaseError, 'insert failed')

            expect { execute_service(serialized_events, store_only: true) }
              .to raise_error(described_class::StoreError, 'ClickHouse::Client::DatabaseError: insert failed')
          end

          it 'raises StoreError wrapping ThrottledError while every insert slot is taken' do
            allow(::AuditEvents::AiAuditEvents::ClickHouseIngest).to receive(:insert)
              .and_raise(::AuditEvents::AiAuditEvents::ClickHouseIngest::ThrottledError, 'insert slots taken')

            expect { execute_service(serialized_events, store_only: true) }
              .to raise_error(
                described_class::StoreError,
                'AuditEvents::AiAuditEvents::ClickHouseIngest::ThrottledError: insert slots taken'
              )
          end
        end
      end
    end

    it 'streams each event via the Streamer' do
      allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)

      expect(::AuditEvents::AiAuditEvents::Streamer)
        .to receive(:stream).with([kind_of(::AuditEvents::AiAuditEvent)] * 2)

      execute_service(serialized_events)
    end

    context 'when the storage setting gates persistence' do
      let(:logger) { instance_double(Gitlab::AuditJsonLogger) }

      before do
        allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
        allow(Gitlab::AuditJsonLogger).to receive(:build).and_return(logger)
        allow(logger).to receive(:info)
      end

      context 'when storage is enabled for the project' do
        before do
          project.project_setting.update!(ai_audit_events_storage_enabled: true)
        end

        it 'logs each event to the audit JSON log' do
          expect(logger).to receive(:info).with(hash_including(cloud_event_id: event_id_one)).ordered
          expect(logger).to receive(:info).with(hash_including(cloud_event_id: event_id_two)).ordered

          execute_service(serialized_events)
        end

        it 'logs a nil created_at when the event has none' do
          # A nil created_at has no partition, so stub the insert to reach the log step.
          allow(::AuditEvents::AiAuditEvent).to receive(:bulk_insert!)

          expect(logger).to receive(:info).with(hash_including(cloud_event_id: event_id_one, created_at: nil))

          execute_service([serialized_events.first.merge('created_at' => nil)])
        end
      end

      context 'when storage is disabled for the project' do
        before do
          project.project_setting.update!(ai_audit_events_storage_enabled: false)
        end

        it 'does not persist the events' do
          expect { execute_service(serialized_events) }
            .not_to change { ::AuditEvents::AiAuditEvent.count }
        end

        it 'does not write the events to the audit JSON log' do
          expect(logger).not_to receive(:info)

          execute_service(serialized_events)
        end

        it 'still streams the events' do
          expect(::AuditEvents::AiAuditEvents::Streamer)
            .to receive(:stream).with([kind_of(::AuditEvents::AiAuditEvent)] * 2)

          execute_service(serialized_events)
        end
      end

      context 'when storage is enabled for only some events in the batch' do
        let_it_be_with_reload(:other_project) { create(:project) }

        let(:mixed_events) do
          [serialized_events.first, serialized_events.last.merge('project_id' => other_project.id)]
        end

        before do
          project.project_setting.update!(ai_audit_events_storage_enabled: true)
          other_project.project_setting.update!(ai_audit_events_storage_enabled: false)
        end

        it 'persists only the events whose scope has storage enabled' do
          execute_service(mixed_events)

          expect(::AuditEvents::AiAuditEvent.pluck(:cloud_event_id)).to contain_exactly(event_id_one)
        end

        it 'logs only the events whose scope has storage enabled' do
          expect(logger).to receive(:info).with(hash_including(cloud_event_id: event_id_one)).once
          expect(logger).not_to receive(:info).with(hash_including(cloud_event_id: event_id_two))

          execute_service(mixed_events)
        end
      end

      context 'when storage is disabled for a namespace-scoped event' do
        let_it_be_with_reload(:group) { create(:group) }

        let(:namespace_events) do
          [serialized_events.first.merge('project_id' => nil, 'namespace_id' => group.id)]
        end

        before do
          group.namespace_settings.update!(ai_audit_events_storage_enabled: false)
        end

        it 'does not persist the events' do
          expect { execute_service(namespace_events) }
            .not_to change { ::AuditEvents::AiAuditEvent.count }
        end

        it 'does not write the events to the audit JSON log' do
          expect(logger).not_to receive(:info)

          execute_service(namespace_events)
        end
      end

      context 'when the project and namespace cannot be resolved' do
        let(:unresolvable_events) do
          [serialized_events.first.merge('project_id' => non_existing_record_id, 'namespace_id' => nil)]
        end

        it 'does not persist the events' do
          expect { execute_service(unresolvable_events) }
            .not_to change { ::AuditEvents::AiAuditEvent.count }
        end

        it 'does not write the events to the audit JSON log' do
          expect(logger).not_to receive(:info)

          execute_service(unresolvable_events)
        end

        it 'still streams the events' do
          expect(::AuditEvents::AiAuditEvents::Streamer)
            .to receive(:stream).with([kind_of(::AuditEvents::AiAuditEvent)])

          execute_service(unresolvable_events)
        end
      end

      context 'when the event has neither a project nor a namespace' do
        let(:unscoped_events) do
          [serialized_events.first.merge('project_id' => nil, 'namespace_id' => nil)]
        end

        it 'does not persist the events' do
          expect { execute_service(unscoped_events) }
            .not_to change { ::AuditEvents::AiAuditEvent.count }
        end

        it 'still streams the events' do
          expect(::AuditEvents::AiAuditEvents::Streamer)
            .to receive(:stream).with([kind_of(::AuditEvents::AiAuditEvent)])

          execute_service(unscoped_events)
        end
      end
    end

    describe 'compliance violation detection' do
      let(:scheduler) { ::AuditEvents::AiAuditEvents::ComplianceViolationScheduler }

      before do
        allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
      end

      context 'when storage is enabled for the project' do
        before do
          project.project_setting.update!(ai_audit_events_storage_enabled: true)
        end

        it 'schedules detection for the stored events after streaming them', :aggregate_failures do
          expect(::AuditEvents::AiAuditEvents::Streamer).to receive(:stream).ordered
          expect(scheduler).to receive(:new).with([kind_of(::AuditEvents::AiAuditEvent)] * 2).ordered
            .and_call_original

          execute_service(serialized_events)
        end

        it 'does not fail the write when scheduling fails', :aggregate_failures do
          error = StandardError.new('scheduling failed')
          allow(scheduler).to receive(:new).and_raise(error)

          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error)
          expect { execute_service(serialized_events) }.to change { ::AuditEvents::AiAuditEvent.count }.by(2)
        end

        it 'does not schedule detection when the store fails' do
          allow(::AuditEvents::AiAuditEvent).to receive(:bulk_insert!)
            .and_raise(ActiveRecord::StatementInvalid, 'database unavailable')

          expect(scheduler).not_to receive(:new)

          expect { execute_service(serialized_events, continue_on_store_error: true) }
            .to raise_error(described_class::StoreError)
        end

        it 'schedules detection when a store-only retry stores the events' do
          expect(scheduler).to receive(:new).with([kind_of(::AuditEvents::AiAuditEvent)] * 2).and_call_original

          execute_service(serialized_events, store_only: true)
        end
      end

      context 'when storage is disabled for the project' do
        before do
          project.project_setting.update!(ai_audit_events_storage_enabled: false)
        end

        it 'does not schedule detection' do
          expect(scheduler).not_to receive(:new)

          execute_service(serialized_events)
        end
      end
    end

    context 'when audit_events is blank' do
      it 'returns early without incrementing storage counters' do
        expect(::AuditEvents::AiAuditEvent).not_to receive(:bulk_insert!)
        expect(described_class::STORED_COUNTER).not_to receive(:increment)
        expect(described_class::BUFFERED_COUNTER).not_to receive(:increment)
        expect(described_class::PG_FALLBACK_COUNTER).not_to receive(:increment)

        execute_service([])
        execute_service(nil)
      end
    end
  end
end
