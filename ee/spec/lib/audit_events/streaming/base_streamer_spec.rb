# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::Streaming::BaseStreamer, feature_category: :audit_events do
  let_it_be(:audit_event) { create(:audit_events_group_audit_event) }
  let(:event_type) { 'delete_issue' }
  let(:streamer) { described_class.new(event_type, audit_event) }

  describe '#initialize' do
    it 'sets audit operation and event' do
      expect(streamer.event_type).to eq(event_type)
      expect(streamer.audit_event).to eq(audit_event)
    end
  end

  describe '#streamable?' do
    it 'raises NotImplementedError' do
      expect { streamer.streamable? }.to raise_error(NotImplementedError)
    end
  end

  describe '#destinations' do
    it 'raises NotImplementedError' do
      expect { streamer.send(:destinations) }.to raise_error(NotImplementedError)
    end
  end

  describe '#execute' do
    let(:destination) { build(:external_audit_event_destination, group: create(:group)) }
    let(:test_streamer) do
      dest = destination
      Class.new(described_class) do
        def streamable?
          true
        end

        define_method(:destinations) { [dest] }
      end
    end

    subject(:execute) { test_streamer.new(event_type, audit_event).execute }

    context 'when not streamable' do
      let(:test_streamer) do
        Class.new(described_class) do
          def streamable?
            false
          end

          def destinations
            []
          end
        end
      end

      it 'does not stream to destinations' do
        expect(AuditEvents::Streaming::Destinations::HttpStreamDestination).not_to receive(:new)
        execute
      end
    end

    context 'when streamable' do
      before do
        allow(destination).to receive(:category).and_return('http')
        stub_feature_flags(audit_event_streaming_via_nats: false)
      end

      context 'when destination is allowed to stream' do
        before do
          allow(destination).to receive(:allowed_to_stream?).and_return(true)
        end

        it 'streams to destinations' do
          expect_next_instance_of(AuditEvents::Streaming::Destinations::HttpStreamDestination) do |streamer|
            expect(streamer).to receive(:deliver)
              .and_return(AuditEvents::Streaming::Outcome.new)
          end

          execute
        end
      end

      context 'when destination is not allowed to stream' do
        before do
          allow(destination).to receive(:allowed_to_stream?).and_return(false)
        end

        it 'does not stream to destinations' do
          expect(AuditEvents::Streaming::Destinations::HttpStreamDestination).not_to receive(:new)

          execute
        end
      end

      context 'when the destination circuit breaker is open' do
        before do
          allow(destination).to receive(:allowed_to_stream?).and_return(true)
          allow(AuditEvents::Streaming::CircuitBreaker)
            .to receive(:reject_open).with([destination], delivery_mode: :per_event, event_count: 1).and_return([])
        end

        it 'does not stream to destinations whose circuit is open' do
          expect(AuditEvents::Streaming::Destinations::HttpStreamDestination).not_to receive(:new)

          execute
        end
      end
    end
  end

  describe '#track_and_stream' do
    let(:destination) { build(:external_audit_event_destination, group: create(:group)) }
    let(:outcome_class) { AuditEvents::Streaming::Outcome }
    let(:context) do
      hash_including(
        audit_event_id: audit_event.id.to_s,
        destination_id: destination.id,
        destination_name: destination.name,
        destination_category: 'http',
        error_category: error_category
      )
    end

    before do
      allow(destination).to receive(:category).and_return('http')
    end

    context 'when the delivery succeeds' do
      let(:response) { instance_double(HTTParty::Response, code: 200) }

      before do
        allow(streamer).to receive(:stream_to_destination).and_return(outcome_class.new(response: response))
      end

      it 'logs success at debug level with destination context' do
        expect(Gitlab::AppLogger).to receive(:debug).with(hash_including(
          message: 'Audit event streamed',
          audit_event_id: audit_event.id.to_s,
          destination_id: destination.id,
          destination_name: destination.name,
          destination_category: 'http',
          event_type: event_type,
          Labkit::Fields::HTTP_STATUS_CODE => 200
        ))

        streamer.send(:track_and_stream, destination)
      end

      context 'when the destination response has no status code' do
        let(:response) { Object.new }

        it 'logs success with a nil status' do
          expect(Gitlab::AppLogger).to receive(:debug).with(hash_including(
            Labkit::Fields::HTTP_STATUS_CODE => nil
          ))

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the audit event is not persisted' do
        let(:audit_event) { build(:audit_events_group_audit_event, stream_id: 'stream-uuid') }

        it 'logs the stream id as the audit event id' do
          expect(Gitlab::AppLogger).to receive(:debug).with(hash_including(audit_event_id: 'stream-uuid'))

          streamer.send(:track_and_stream, destination)
        end
      end

      it 'records a circuit breaker success and does not report anything', :aggregate_failures do
        expect(AuditEvents::Streaming::CircuitBreaker).to receive(:record_success).with(destination)
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
        expect(Gitlab::ErrorTracking).not_to receive(:log_exception)

        streamer.send(:track_and_stream, destination)
      end
    end

    context 'when the delivery is slow or rejected' do
      let(:response) { instance_double(HTTParty::Response, code: 200) }
      let(:slow_or_rejected_line) { hash_including(message: 'Audit event delivery slow or rejected') }
      let(:slow_delivery_seconds) { AuditEvents::Streaming::Outcome::SLOW_DELIVERY_SECONDS }

      before do
        allow(Gitlab::AppLogger).to receive(:debug)
        allow(streamer).to receive(:stream_to_destination).and_return(outcome)
      end

      context 'when the delivery is fast and accepted' do
        let(:outcome) { outcome_class.new(response: response, duration_s: 0.3) }

        it 'does not log at info' do
          expect(Gitlab::AppLogger).not_to receive(:info).with(slow_or_rejected_line)

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the delivery is slow and accepted' do
        let(:outcome) { outcome_class.new(response: response, duration_s: 4.2) }

        it 'logs the destination, root namespace, duration and status at info' do
          expect(Gitlab::AppLogger).to receive(:info).with({
            message: 'Audit event delivery slow or rejected',
            audit_event_id: audit_event.id.to_s,
            destination_id: destination.id,
            destination_category: 'http',
            Labkit::Fields::GL_ROOT_NAMESPACE_ID => audit_event.root_group_entity.id,
            Labkit::Fields::DURATION_S => 4.2,
            Labkit::Fields::HTTP_STATUS_CODE => 200,
            error_category: nil
          })

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the destination rejects a slow request with the flag on' do
        let(:error) { AuditEvents::Streaming::Destinations::DestinationError.new(503) }
        let(:outcome) { outcome_class.new(error: error, error_category: :server_error, duration_s: 5.0) }

        before do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
        end

        it 'logs the status carried by the error' do
          expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
            message: 'Audit event delivery slow or rejected',
            Labkit::Fields::HTTP_STATUS_CODE => 503,
            Labkit::Fields::DURATION_S => 5.0,
            error_category: :server_error
          ))

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the destination rejects a fast request with the flag on' do
        let(:error) { AuditEvents::Streaming::Destinations::DestinationError.new(403) }
        let(:outcome) { outcome_class.new(error: error, error_category: :auth, duration_s: 0.3) }

        before do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
        end

        it 'leaves the rejection to the failure log' do
          expect(Gitlab::AppLogger).not_to receive(:info).with(slow_or_rejected_line)

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when a rejected delivery carries request details' do
        let(:outcome) do
          outcome_class.new(response: instance_double(HTTParty::Response, code: 400), duration_s: 0.3).tap do |o|
            o.details = { body_bytes: 1234, gcp_error_status: 'INVALID_ARGUMENT' }
          end
        end

        it 'adds them to the line' do
          expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
            message: 'Audit event delivery slow or rejected',
            body_bytes: 1234,
            gcp_error_status: 'INVALID_ARGUMENT'
          ))

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when a failed delivery carries request details' do
        let(:error) { AuditEvents::Streaming::Destinations::DestinationError.new(400) }
        let(:outcome) do
          outcome_class.new(error: error, error_category: :client_error, duration_s: 0.3).tap do |o|
            o.details = { body_bytes: 1234, gcp_error_status: 'INVALID_ARGUMENT' }
          end
        end

        it 'adds them to the failure log' do
          expect(Gitlab::ErrorTracking).to receive(:log_exception)
            .with(error, hash_including(body_bytes: 1234, gcp_error_status: 'INVALID_ARGUMENT'))

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the audit event has no root group' do
        let_it_be(:audit_event) { create(:audit_events_instance_audit_event) }
        let(:outcome) { outcome_class.new(response: response, duration_s: 4.2) }

        it 'logs a nil root namespace' do
          expect(Gitlab::AppLogger).to receive(:info)
            .with(hash_including(Labkit::Fields::GL_ROOT_NAMESPACE_ID => nil))

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the delivery takes exactly the slow threshold' do
        let(:outcome) { outcome_class.new(response: response, duration_s: slow_delivery_seconds) }

        it 'logs at info' do
          expect(Gitlab::AppLogger).to receive(:info).with(slow_or_rejected_line)

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the delivery is just below the slow threshold' do
        let(:outcome) { outcome_class.new(response: response, duration_s: slow_delivery_seconds - 0.001) }

        it 'does not log at info' do
          expect(Gitlab::AppLogger).not_to receive(:info).with(slow_or_rejected_line)

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the delivery is fast but rejected' do
        let(:response) { instance_double(HTTParty::Response, code: 413) }
        let(:outcome) { outcome_class.new(response: response, duration_s: 0.3) }

        it 'logs the status at info' do
          expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
            message: 'Audit event delivery slow or rejected',
            Labkit::Fields::DURATION_S => 0.3,
            Labkit::Fields::HTTP_STATUS_CODE => 413,
            error_category: nil
          ))

          streamer.send(:track_and_stream, destination)
        end
      end

      context 'when the delivery is slow and fails' do
        let(:outcome) { outcome_class.new(error: Net::OpenTimeout.new, error_category: :timeout, duration_s: 5.0) }

        it 'logs the error category at info' do
          expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
            message: 'Audit event delivery slow or rejected',
            Labkit::Fields::DURATION_S => 5.0,
            Labkit::Fields::HTTP_STATUS_CODE => nil,
            error_category: :timeout
          ))

          streamer.send(:track_and_stream, destination)
        end
      end
    end

    context 'when the delivery fails on the destination side' do
      let(:error) { Errno::ECONNREFUSED.new('connection refused') }
      let(:error_category) { :connection }

      before do
        allow(streamer).to receive(:stream_to_destination)
          .and_return(outcome_class.new(error: error, error_category: error_category))
      end

      it 'logs the error with its class, records a breaker failure and does not report to Sentry',
        :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(error, context)
        expect(AuditEvents::Streaming::CircuitBreaker).to receive(:record_failure).with(destination)
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        streamer.send(:track_and_stream, destination)
      end
    end

    context 'when the destination rejects the request with a 4xx' do
      let(:error) { AuditEvents::Streaming::Destinations::DestinationError.new(403) }
      let(:error_category) { :auth }

      before do
        allow(streamer).to receive(:stream_to_destination)
          .and_return(outcome_class.new(error: error, error_category: error_category))
      end

      it 'logs the rejection as an auth failure and does not report it to Sentry', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(error, context)
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        streamer.send(:track_and_stream, destination)
      end

      it 'records a circuit breaker failure for the destination', :aggregate_failures do
        expect(AuditEvents::Streaming::CircuitBreaker).to receive(:record_failure).with(destination)
        expect(AuditEvents::Streaming::CircuitBreaker).not_to receive(:record_success)

        streamer.send(:track_and_stream, destination)
      end
    end

    context 'when the delivery fails on the GitLab side' do
      let(:error) { RuntimeError.new('bug') }
      let(:error_category) { :internal_error }

      before do
        allow(streamer).to receive(:stream_to_destination)
          .and_return(outcome_class.new(error: error, error_category: error_category))
      end

      it 'reports the error with its class and leaves the breaker alone', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, context)
        expect(AuditEvents::Streaming::CircuitBreaker).not_to receive(:record_failure)

        streamer.send(:track_and_stream, destination)
      end
    end

    context 'when streaming raises before delivery' do
      let(:error) { ArgumentError.new('Stream destination class for category not found: invalid') }
      let(:error_category) { :internal_error }

      before do
        allow(streamer).to receive(:stream_to_destination).and_raise(error)
      end

      it 'reports it as an internal error and does not raise', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, context)

        expect { streamer.send(:track_and_stream, destination) }.not_to raise_error
      end
    end

    context 'when track_audit_event fails' do
      let(:error) { StandardError.new('internal event tracking error') }
      let(:error_category) { :internal_error }

      before do
        allow(streamer).to receive(:track_audit_event).and_raise(error)
      end

      it 'reports it as an internal error and does not attempt to stream', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, context)
        expect(streamer).not_to receive(:stream_to_destination)

        expect { streamer.send(:track_and_stream, destination) }.not_to raise_error
      end
    end
  end

  describe '#stream_to_destination' do
    let(:destination) { create(:external_audit_event_destination, group: create(:group)) }

    subject(:stream_to_destination) { streamer.send(:stream_to_destination, destination) }

    before do
      allow(destination).to receive(:category).and_return('http')
    end

    context 'when destination category is valid' do
      context 'when the batch-schema feature flag is disabled (legacy single-object)' do
        before do
          stub_feature_flags(audit_event_streaming_via_nats: false)
        end

        it 'streams a single-object body' do
          expect_next_instance_of(AuditEvents::Streaming::Destinations::HttpStreamDestination,
            event_type, audit_event, destination) do |stream_dest|
            expect(stream_dest).to receive(:deliver).with(batch_schema: false)
          end

          stream_to_destination
        end
      end

      context 'when the batch-schema feature flag is enabled for the group' do
        before do
          allow(::Gitlab::Nats).to receive(:enabled?).and_return(true)
          stub_feature_flags(audit_event_streaming_via_nats: audit_event.root_group_entity)
        end

        it 'streams using the batch (array) schema so it matches the NATS path' do
          expect_next_instance_of(AuditEvents::Streaming::Destinations::HttpStreamDestination,
            event_type, audit_event, destination) do |stream_dest|
            expect(stream_dest).to receive(:deliver).with(batch_schema: true)
          end

          stream_to_destination
        end
      end

      context 'when the event is instance-scoped (no root group)' do
        before do
          allow(::Gitlab::Nats).to receive(:enabled?).and_return(true)
          allow(audit_event).to receive(:root_group_entity).and_return(nil)
        end

        it 'checks the flag against :instance and uses the batch schema when enabled' do
          expect(::Feature).to receive(:enabled?)
            .with(:audit_event_streaming_via_nats, :instance).and_return(true)
          expect_next_instance_of(AuditEvents::Streaming::Destinations::HttpStreamDestination,
            event_type, audit_event, destination) do |stream_dest|
            expect(stream_dest).to receive(:deliver).with(batch_schema: true)
          end

          stream_to_destination
        end
      end

      context 'when NATS is not enabled (schema switch must not apply)' do
        before do
          allow(::Gitlab::Nats).to receive(:enabled?).and_return(false)
          stub_feature_flags(audit_event_streaming_via_nats: audit_event.root_group_entity)
        end

        it 'keeps the single-object body even with the flag on' do
          expect_next_instance_of(AuditEvents::Streaming::Destinations::HttpStreamDestination,
            event_type, audit_event, destination) do |stream_dest|
            expect(stream_dest).to receive(:deliver).with(batch_schema: false)
          end

          stream_to_destination
        end
      end

      context 'when the group is not on the NATS rollout flag' do
        using RSpec::Parameterized::TableSyntax

        let(:cutoff) { AuditEvents::ExternallyStreamable::BATCHED_PAYLOAD_SINCE }
        let(:destination) do
          create(:audit_events_group_external_streaming_destination, group: audit_event.root_group_entity,
            created_at: created_at)
        end

        before do
          stub_feature_flags(audit_event_streaming_via_nats: false)
          allow(::Gitlab::Nats).to receive_messages(enabled?: nats_enabled, configured?: nats_configured)
        end

        where(:nats_configured, :nats_enabled, :created_before_cutoff, :batch_schema) do
          true  | true  | false | true
          true  | true  | true  | false
          true  | false | false | true
          true  | false | true  | false
          false | false | false | false
        end

        with_them do
          let(:created_at) { created_before_cutoff ? cutoff - 1.second : cutoff }

          it 'picks the schema from when the destination was created' do
            expect_next_instance_of(AuditEvents::Streaming::Destinations::HttpStreamDestination,
              event_type, audit_event, destination) do |stream_dest|
              expect(stream_dest).to receive(:deliver).with(batch_schema: batch_schema)
            end

            stream_to_destination
          end
        end
      end
    end

    context 'when destination category is aws' do
      before do
        allow(destination).to receive(:category).and_return('aws')
        stub_feature_flags(audit_event_streaming_via_nats: false)
      end

      it 'uses AmazonS3StreamDestination' do
        expect_next_instance_of(AuditEvents::Streaming::Destinations::AmazonS3StreamDestination,
          event_type, audit_event, destination) do |stream_dest|
          expect(stream_dest).to receive(:deliver).with(batch_schema: false)
        end

        stream_to_destination
      end
    end

    context 'when destination category is gcp' do
      before do
        allow(destination).to receive(:category).and_return('gcp')
        stub_feature_flags(audit_event_streaming_via_nats: false)
      end

      it 'uses GoogleCloudLoggingStreamDestination' do
        expect_next_instance_of(AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination,
          event_type, audit_event, destination) do |stream_dest|
          expect(stream_dest).to receive(:deliver).with(batch_schema: false)
        end

        stream_to_destination
      end
    end

    context 'when destination category is invalid' do
      before do
        allow(destination).to receive(:category).and_return('invalid')
      end

      it 'raises ArgumentError' do
        expect { stream_to_destination }
          .to raise_error(ArgumentError, 'Stream destination class for category not found: invalid')
      end
    end
  end

  describe '#track_audit_event' do
    subject(:track_audit_event) { streamer.send(:track_audit_event) }

    using RSpec::Parameterized::TableSyntax

    context 'with different audit operations' do
      where(:operation, :internal) do
        'delete_epic'       | true
        'delete_issue'      | true
        'delete_merge_request' | true
        'delete_work_item'  | true
        'project_created'   | false
        'unknown_operation' | false
      end

      with_them do
        let(:event_type) { operation }

        it 'tracks internal events appropriately' do
          if internal
            expect(streamer).to receive(:track_internal_event)
              .with('trigger_audit_event', additional_properties: { label: operation })
          else
            expect(streamer).not_to receive(:track_internal_event)
          end

          track_audit_event
        end
      end
    end
  end
end
