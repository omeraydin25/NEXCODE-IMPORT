# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::Streaming::Destinations::GoogleCloudLoggingStreamDestination, feature_category: :audit_events do
  let_it_be(:audit_event) { create(:audit_events_group_audit_event) }
  let(:event_type) { 'event_type' }
  let(:destination) { create(:audit_events_instance_external_streaming_destination, :gcp) }
  let(:google_cloud_destination) { described_class.new(event_type, audit_event, destination) }
  let(:success_response) { instance_double(HTTParty::Response, code: 200, success?: true) }

  describe '#stream' do
    let(:gcp_logger) { instance_double(AuditEvents::GoogleCloud::LoggingService::Logger) }

    before do
      allow(AuditEvents::GoogleCloud::LoggingService::Logger).to receive(:new).and_return(gcp_logger)
    end

    it 'logs the audit event to Google Cloud Logging' do
      expect(gcp_logger).to receive(:log).with(
        destination.config["clientEmail"],
        destination.secret_token,
        google_cloud_destination.send(:json_payload)
      ).and_return(success_response)

      google_cloud_destination.stream
    end

    context 'when the Logging API rejects the write' do
      let(:rejected_response) { instance_double(HTTParty::Response, code: 403, success?: false, body: '') }

      before do
        allow(gcp_logger).to receive(:log).and_return(rejected_response)
      end

      it 'raises a DestinationError carrying the status' do
        expect { google_cloud_destination.stream }
          .to raise_error(AuditEvents::Streaming::Destinations::DestinationError) { |e| expect(e.status).to eq(403) }
      end

      context 'when the audit_event_streaming_fail_on_non_2xx_response flag is disabled' do
        before do
          stub_feature_flags(audit_event_streaming_fail_on_non_2xx_response: false)
        end

        it 'returns the response so the delivery still counts as successful' do
          expect(google_cloud_destination.stream).to eq(rejected_response)
        end
      end
    end

    context 'when an error occurs' do
      before do
        allow(gcp_logger).to receive(:log).and_raise(StandardError.new('GCP error'))
      end

      it 'raises the exception to be handled by the caller' do
        expect { google_cloud_destination.stream }.to raise_error(StandardError, 'GCP error')
      end
    end
  end

  describe '#deliver' do
    def error_category_for(error)
      allow(google_cloud_destination).to receive(:stream).and_raise(error)

      google_cloud_destination.deliver.error_category
    end

    it 'maps a rejected credential to auth' do
      error = Signet::AuthorizationError.new('unauthorized', response: Faraday::Response.new(status: 401))

      expect(error_category_for(error)).to eq(:auth)
    end

    it 'maps a token fetch that ran out of retries to connection' do
      error = Signet::AuthorizationError.new('Unexpected error: #<Faraday::ConnectionFailed>')

      expect(error_category_for(error)).to eq(:connection)
    end

    it 'maps a bad private key to invalid_config, not to an SSL failure' do
      expect(error_category_for(OpenSSL::PKey::RSAError.new('bad key'))).to eq(:invalid_config)
    end

    it 'keeps transport errors from the shared mapping' do
      expect(error_category_for(Errno::ECONNREFUSED.new)).to eq(:connection)
    end

    it 'classifies a generic error as an internal error so it reaches Sentry' do
      expect(error_category_for(RuntimeError.new('gcp'))).to eq(:internal_error)
    end

    it 'classifies a bug inside the adapter as an internal error' do
      expect(error_category_for(NoMethodError.new('undefined method'))).to eq(:internal_error)
    end

    context 'when the Logging API responds' do
      let(:gcp_logger) { instance_double(AuditEvents::GoogleCloud::LoggingService::Logger) }

      before do
        allow(AuditEvents::GoogleCloud::LoggingService::Logger).to receive(:new).and_return(gcp_logger)
      end

      def error_category_for_status(status)
        allow(gcp_logger).to receive(:log)
          .and_return(instance_double(HTTParty::Response, code: status, success?: status.between?(200, 299), body: ''))

        google_cloud_destination.deliver.error_category
      end

      it 'treats a 2xx response as delivered' do
        allow(gcp_logger).to receive(:log).and_return(success_response)

        expect(google_cloud_destination.deliver).to be_delivered
      end

      it 'maps a rejected write to its status category', :aggregate_failures do
        expect(error_category_for_status(401)).to eq(:auth)
        expect(error_category_for_status(403)).to eq(:auth)
        expect(error_category_for_status(404)).to eq(:not_found)
        expect(error_category_for_status(429)).to eq(:rate_limited)
        expect(error_category_for_status(500)).to eq(:server_error)
      end
    end
  end

  describe '#json_payload' do
    subject(:json_payload) { google_cloud_destination.send(:json_payload) }

    it 'returns a JSON string with the correct structure' do
      payload = Gitlab::Json.parse(json_payload)

      expect(payload).to be_a(Hash)
      expect(payload['entries']).to be_an(Array)
      expect(payload['entries'].first).to include(
        'logName',
        'resource',
        'severity',
        'jsonPayload'
      )
    end
  end

  describe '#log_entry' do
    subject(:log_entry) { google_cloud_destination.send(:log_entry) }

    it 'returns a hash with the correct structure' do
      expect(log_entry).to include(
        'logName' => a_kind_of(String),
        'resource' => { 'type' => 'global' },
        'severity' => 'INFO',
        'jsonPayload' => a_kind_of(Hash)
      )
    end

    context 'when request_body contains invalid JSON' do
      before do
        allow(google_cloud_destination).to receive(:request_body).and_return('invalid json {')
      end

      it 'raises an error for truly invalid JSON' do
        expect { log_entry }.to raise_error(JSON::ParserError)
      end
    end

    context 'when request_body exceeds safe_parse limits' do
      before do
        # Mock safe_parse to raise limit error, but parse succeeds
        allow(::Gitlab::Json).to receive(:safe_parse).and_raise(JSON::ParserError.new('limit exceeded'))
        allow(::Gitlab::Json).to receive(:parse).and_return({ 'large_event' => 'data' })
      end

      it 'falls back to parse to preserve audit data' do
        expect(log_entry['jsonPayload']).to eq({ 'large_event' => 'data' })
      end
    end

    context 'when request_body is valid JSON' do
      it 'parses the JSON correctly' do
        expect(log_entry['jsonPayload']).to be_a(Hash)
        expect(log_entry['jsonPayload']).to include('id', 'author_name')
      end
    end

    it 'identifies the entry by the event id and time so Cloud Logging can drop a duplicate delivery',
      :aggregate_failures do
      expect(log_entry['insertId']).to eq(audit_event.id.to_s)
      expect(log_entry['timestamp']).to eq(audit_event.created_at.as_json)
    end

    context 'when the event has no id or created_at' do
      before do
        allow(google_cloud_destination).to receive(:request_body).and_return({ 'event_type' => 'type_a' }.to_json)
      end

      it 'lets Cloud Logging assign them' do
        expect(log_entry.keys).not_to include('insertId', 'timestamp')
      end
    end

    context 'when the event is stream-only' do
      let(:stream_only_event) { build(:audit_events_group_audit_event, id: nil, stream_id: 'stream-123') }
      let(:google_cloud_destination) { described_class.new(event_type, stream_only_event, destination) }

      it 'uses the stream id, which the NATS path and the Sidekiq fallback share' do
        expect(log_entry['insertId']).to eq('stream-123')
      end
    end
  end

  describe '#full_log_path' do
    subject(:full_log_path) { google_cloud_destination.send(:full_log_path) }

    it 'returns the correct log path' do
      path = "projects/#{destination.config['googleProjectIdName']}/logs/#{destination.config['logIdName']}"
      expect(full_log_path).to eq(path)
    end
  end

  describe '#stream_batch' do
    let(:batch_destination) { described_class.for_batch(destination) }
    let(:gcp_logger) { instance_double(AuditEvents::GoogleCloud::LoggingService::Logger) }
    let(:event_bodies) do
      [
        { 'id' => '10', 'event_type' => 'type_a' },
        { 'id' => '11', 'event_type' => 'type_b' }
      ]
    end

    before do
      allow(AuditEvents::GoogleCloud::LoggingService::Logger).to receive(:new).and_return(gcp_logger)
    end

    it 'logs all events as a multi-entry payload', :aggregate_failures do
      expect(gcp_logger).to receive(:log) do |_email, _token, payload|
        entries = ::Gitlab::Json.parse(payload)['entries']
        expect(entries.size).to eq(2)
        expect(entries.map { |e| e['jsonPayload']['id'] }).to contain_exactly('10', '11')
        success_response
      end

      batch_destination.stream_batch(event_bodies)
    end

    context 'when the events carry their creation time', :freeze_time do
      def created(at)
        at.utc.iso8601(3)
      end

      def sent_entries(bodies)
        entries = nil
        allow(gcp_logger).to receive(:log) do |_email, _token, payload|
          entries = ::Gitlab::Json.parse(payload)['entries'].map { |e| e.slice('insertId', 'timestamp') }
          success_response
        end

        batch_destination.stream_batch(bodies)
        entries
      end

      it 'sets each entry insertId to the event id and timestamp to its created_at' do
        bodies = [
          { 'id' => 10, 'event_type' => 'type_a', 'created_at' => created(1.minute.ago) },
          { 'id' => '11', 'event_type' => 'type_b', 'created_at' => created(23.hours.ago) },
          { 'id' => '12', 'event_type' => 'type_c', 'created_at' => created(23.hours.from_now) }
        ]

        expect(sent_entries(bodies)).to contain_exactly(
          { 'insertId' => '10', 'timestamp' => created(1.minute.ago) },
          { 'insertId' => '11', 'timestamp' => created(23.hours.ago) },
          { 'insertId' => '12', 'timestamp' => created(23.hours.from_now) }
        )
      end

      # Cloud Logging silently drops an entry older than the log bucket's retention
      # (1 day at the shortest) and rejects one more than 1 day ahead.
      it 'keeps the receive time for an event outside the window', :aggregate_failures do
        bodies = [
          { 'id' => '20', 'event_type' => 'old', 'created_at' => created(25.hours.ago) },
          { 'id' => '21', 'event_type' => 'ahead', 'created_at' => created(25.hours.from_now) },
          { 'id' => '22', 'event_type' => 'invalid', 'created_at' => 'not a time' }
        ]

        expect(sent_entries(bodies)).to contain_exactly(
          { 'insertId' => '20' }, { 'insertId' => '21' }, { 'insertId' => '22' }
        )
      end
    end

    it 'asks Google to write the valid entries even if another entry fails' do
      expect(gcp_logger).to receive(:log) do |_email, _token, payload|
        expect(::Gitlab::Json.parse(payload)).to include('partialSuccess' => true)
        success_response
      end

      batch_destination.stream_batch(event_bodies)
    end
  end

  describe '#deliver_batch details' do
    let(:batch_destination) { described_class.for_batch(destination) }
    let(:gcp_logger) { instance_double(AuditEvents::GoogleCloud::LoggingService::Logger) }
    let(:large_body) { { 'id' => '11', 'event_type' => 'type_b', 'note' => 'x' * 300 } }
    let(:event_bodies) { [{ 'id' => '10', 'event_type' => 'type_a' }, large_body] }
    let(:sent_payload) { [] }

    before do
      allow(AuditEvents::GoogleCloud::LoggingService::Logger).to receive(:new).and_return(gcp_logger)
      allow(gcp_logger).to receive(:log) do |_email, _token, payload|
        sent_payload << payload
        response
      end
    end

    def largest_entry_bytes
      ::Gitlab::Json.parse(sent_payload.first)['entries'].map { |entry| entry.to_json.bytesize }.max
    end

    context 'when the write is accepted' do
      let(:response) { success_response }

      it 'reports only the request size' do
        expect(batch_destination.deliver_batch(event_bodies).details)
          .to eq(body_bytes: sent_payload.first.bytesize)
      end
    end

    context 'when Google rejects one entry of a partialSuccess write' do
      let(:error_body) do
        {
          error: {
            code: 400,
            message: 'Log entry with size 300.1K exceeds maximum size of 256.0K',
            status: 'INVALID_ARGUMENT',
            details: [{
              '@type' => described_class::PARTIAL_ERRORS_TYPE,
              logEntryErrors: { '1' => { code: 3, message: 'Log entry with size 300.1K exceeds maximum size' } }
            }]
          }
        }.to_json
      end

      let(:response) { instance_double(HTTParty::Response, code: 400, success?: false, body: error_body) }

      it 'reports the request size, Google status, failed entry count and largest entry, not the message' do
        expect(batch_destination.deliver_batch(event_bodies).details).to eq(
          body_bytes: sent_payload.first.bytesize,
          gcp_error_status: 'INVALID_ARGUMENT',
          gcp_failed_entry_count: 1,
          max_entry_bytes: largest_entry_bytes
        )
      end

      # A redelivery would write the valid entries again and still fail on the rejected one.
      it 'counts the write as delivered but rejected, so the batch is not redelivered', :aggregate_failures do
        outcome = batch_destination.deliver_batch(event_bodies)

        expect(outcome).to be_delivered
        expect(outcome).to be_rejected
      end

      context 'when every entry is rejected' do
        let(:event_bodies) { [large_body] }
        let(:error_body) do
          {
            error: {
              code: 400,
              status: 'INVALID_ARGUMENT',
              details: [{ '@type' => described_class::PARTIAL_ERRORS_TYPE, logEntryErrors: { '0' => { code: 3 } } }]
            }
          }.to_json
        end

        it 'fails the delivery, because nothing was stored', :aggregate_failures do
          outcome = batch_destination.deliver_batch(event_bodies)

          expect(outcome).not_to be_delivered
          expect(outcome.error_category).to eq(:client_error)
          expect(outcome.details).to include(gcp_error_status: 'INVALID_ARGUMENT', gcp_failed_entry_count: 1)
        end
      end
    end

    context 'when the error body is not JSON' do
      let(:response) { instance_double(HTTParty::Response, code: 502, success?: false, body: '<html>Bad Gateway</html>') }

      it 'still reports the outcome and the sizes, without Google fields', :aggregate_failures do
        outcome = batch_destination.deliver_batch(event_bodies)

        expect(outcome.error_category).to eq(:server_error)
        expect(outcome.details).to eq(body_bytes: sent_payload.first.bytesize, max_entry_bytes: largest_entry_bytes)
      end
    end

    context 'when collecting the details raises' do
      let(:response) { instance_double(HTTParty::Response, code: 400, success?: false, body: '{}') }

      before do
        allow(batch_destination).to receive(:rejection_details).and_raise(NoMethodError, 'details bug')
      end

      it 'does not change the delivery outcome', :aggregate_failures do
        outcome = batch_destination.deliver_batch(event_bodies)

        expect(outcome.error_category).to eq(:client_error)
        expect(outcome.details).to eq(body_bytes: sent_payload.first.bytesize)
      end
    end

    context 'when the error is not a partialSuccess write' do
      let(:response) do
        instance_double(HTTParty::Response, code: 403, success?: false,
          body: { error: { code: 403, status: 'PERMISSION_DENIED' } }.to_json)
      end

      it 'reports the Google status without a failed entry count, and fails the delivery', :aggregate_failures do
        outcome = batch_destination.deliver_batch(event_bodies)

        expect(outcome.error_category).to eq(:auth)
        expect(outcome.details).to eq(body_bytes: sent_payload.first.bytesize, gcp_error_status: 'PERMISSION_DENIED',
          max_entry_bytes: largest_entry_bytes)
      end
    end
  end

  describe '#deliver with the batch schema' do
    let(:gcp_logger) { instance_double(AuditEvents::GoogleCloud::LoggingService::Logger) }
    let(:sent_payload) { [] }

    before do
      allow(AuditEvents::GoogleCloud::LoggingService::Logger).to receive(:new).and_return(gcp_logger)
    end

    it 'logs the single event as a one-entry payload (batch schema)', :aggregate_failures do
      expect(gcp_logger).to receive(:log) do |_email, _token, payload|
        entries = ::Gitlab::Json.parse(payload)['entries']
        expect(entries.size).to eq(1)
        expect(entries.first['jsonPayload']).to include('id' => audit_event.id.to_s)
        success_response
      end

      expect(google_cloud_destination.deliver(batch_schema: true)).to be_delivered
    end

    it 'reports the details of the request it sent' do
      rejected = instance_double(HTTParty::Response, code: 403, success?: false,
        body: { error: { code: 403, status: 'PERMISSION_DENIED' } }.to_json)
      allow(gcp_logger).to receive(:log) do |_email, _token, payload|
        sent_payload << payload
        rejected
      end

      expect(google_cloud_destination.deliver(batch_schema: true).details).to include(
        body_bytes: sent_payload.first.bytesize, gcp_error_status: 'PERMISSION_DENIED'
      )
    end

    it 'fails when Google rejects the only entry', :aggregate_failures do
      rejected = instance_double(HTTParty::Response, code: 400, success?: false,
        body: { error: { code: 400, status: 'INVALID_ARGUMENT', details: [
          { '@type' => described_class::PARTIAL_ERRORS_TYPE, logEntryErrors: { '0' => { code: 3 } } }
        ] } }.to_json)
      allow(gcp_logger).to receive(:log).and_return(rejected)

      outcome = google_cloud_destination.deliver(batch_schema: true)

      expect(outcome).not_to be_delivered
      expect(outcome.error_category).to eq(:client_error)
    end
  end
end
