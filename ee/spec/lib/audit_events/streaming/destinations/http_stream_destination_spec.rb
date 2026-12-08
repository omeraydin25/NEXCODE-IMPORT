# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::Streaming::Destinations::HttpStreamDestination, feature_category: :audit_events do
  let_it_be(:audit_event) { create(:audit_events_group_audit_event) }
  let(:event_type) { 'event_type' }
  let(:destination) { create(:audit_events_instance_external_streaming_destination, :http) }
  let(:http_destination) { described_class.new(event_type, audit_event, destination) }
  let(:success_response) { instance_double(HTTParty::Response, code: 200, success?: true) }

  describe '#stream' do
    subject(:stream) { http_destination.stream }

    let(:request_body) { http_destination.send(:request_body) }
    let(:request_headers) { http_destination.send(:build_headers) }

    context 'when URL is valid' do
      before do
        allow(Gitlab::HTTP).to receive(:post).and_return(success_response)
      end

      it 'makes HTTP post request with correct parameters' do
        expect(Gitlab::HTTP).to receive(:post).with(
          destination.config["url"],
          body: request_body,
          headers: request_headers,
          open_timeout: 8.seconds,
          read_timeout: 8.seconds,
          write_timeout: 8.seconds
        )
        stream
      end

      it 'reports the size of the request body on the outcome' do
        expect(http_destination.deliver.details).to eq(body_bytes: request_body.bytesize)
      end
    end

    context 'when URL is invalid' do
      before do
        allow(Gitlab::HTTP).to receive(:post).and_raise(URI::InvalidURIError.new('Invalid URL'))
      end

      it 'raises the exception to be handled by the caller' do
        expect { stream }.to raise_error(URI::InvalidURIError, 'Invalid URL')
      end
    end

    context 'when an HTTP error occurs' do
      before do
        allow(Gitlab::HTTP).to receive(:post).and_raise(Gitlab::HTTP_V2::BlockedUrlError.new('URL is blocked'))
      end

      it 'raises the exception to be handled by the caller' do
        expect { stream }.to raise_error(Gitlab::HTTP_V2::BlockedUrlError, 'URL is blocked')
      end
    end

    context 'when the destination responds with a non-2xx status' do
      let(:rejected_response) { instance_double(HTTParty::Response, code: 403, success?: false) }

      before do
        allow(Gitlab::HTTP).to receive(:post).and_return(rejected_response)
      end

      it 'raises a DestinationError carrying the status and no response body' do
        expect { stream }.to raise_error(AuditEvents::Streaming::Destinations::DestinationError) do |error|
          expect(error.status).to eq(403)
          expect(error.message).to eq('Destination responded with HTTP 403')
        end
      end

      context 'when the audit_event_streaming_fail_on_non_2xx_response flag is disabled' do
        before do
          stub_feature_flags(audit_event_streaming_fail_on_non_2xx_response: false)
        end

        it 'returns the response so the delivery still counts as successful' do
          expect(stream).to eq(rejected_response)
        end
      end

      context 'when the flag is enabled for the destination group only' do
        let(:destination) { create(:audit_events_group_external_streaming_destination, :http) }
        let(:other_destination) { create(:audit_events_group_external_streaming_destination, :http) }

        before do
          stub_feature_flags(audit_event_streaming_fail_on_non_2xx_response: destination.group)
        end

        it 'fails deliveries for that group and leaves other groups unchanged', :aggregate_failures do
          expect { stream }.to raise_error(AuditEvents::Streaming::Destinations::DestinationError)
          expect(described_class.new(event_type, audit_event, other_destination).stream).to eq(rejected_response)
        end
      end
    end

    context 'when a real HTTP response carries a non-2xx status' do
      before do
        stub_full_request(destination.config["url"], method: :post, port: 443)
          .to_return(status: 503, body: 'try later')
      end

      it 'raises a DestinationError built from the response code' do
        expect { stream }.to raise_error(
          AuditEvents::Streaming::Destinations::DestinationError, 'Destination responded with HTTP 503'
        )
      end
    end
  end

  describe '#deliver' do
    def error_category_for(status)
      allow(Gitlab::HTTP).to receive(:post)
        .and_return(instance_double(HTTParty::Response, code: status, success?: status.between?(200, 299)))

      http_destination.deliver.error_category
    end

    it 'treats a 2xx response as delivered' do
      allow(Gitlab::HTTP).to receive(:post).and_return(success_response)

      expect(http_destination.deliver).to be_delivered
    end

    it 'maps a rejected request to its status category', :aggregate_failures do
      expect(error_category_for(401)).to eq(:auth)
      expect(error_category_for(403)).to eq(:auth)
      expect(error_category_for(404)).to eq(:not_found)
      expect(error_category_for(429)).to eq(:rate_limited)
      expect(error_category_for(500)).to eq(:server_error)
    end

    it 'treats a redirect that survived following as a misconfigured destination' do
      expect(error_category_for(301)).to eq(:invalid_config)
    end
  end

  describe '#stream_batch' do
    let(:batch_destination) { described_class.for_batch(destination) }
    let(:event_bodies) do
      [
        { 'id' => '1', 'event_type' => 'type_a', 'foo' => 'bar' },
        { 'id' => '2', 'event_type' => 'type_b', 'baz' => 'qux' }
      ]
    end

    it 'fails the whole batch when the destination rejects it' do
      allow(Gitlab::HTTP).to receive(:post).and_return(instance_double(HTTParty::Response, code: 503, success?: false))

      expect(batch_destination.deliver_batch(event_bodies).error_category).to eq(:server_error)
    end

    it 'posts a JSON array body and omits the per-request event-type header', :aggregate_failures do
      expect(Gitlab::HTTP).to receive(:post).with(
        destination.config["url"],
        body: Gitlab::Json::LimitedEncoder.encode(event_bodies, limit: described_class::REQUEST_BODY_SIZE_LIMIT),
        headers: destination.headers_hash,
        open_timeout: 8.seconds,
        read_timeout: 8.seconds,
        write_timeout: 8.seconds
      ) do |_url, headers:, **|
        expect(headers).not_to have_key(described_class::EVENT_TYPE_HEADER_KEY)
        expect(headers).to have_key(described_class::STREAMING_TOKEN_HEADER_KEY)
        success_response
      end

      batch_destination.stream_batch(event_bodies)
    end
  end

  describe '#deliver with the batch schema' do
    it 'posts the single event as a one-element JSON array without the event-type header', :aggregate_failures do
      # id is stringified to match the NATS path (stable_id is a string).
      body_hash = http_destination.send(:event_body_hash).merge('id' => audit_event.id.to_s)

      expect(Gitlab::HTTP).to receive(:post).with(
        destination.config["url"],
        body: Gitlab::Json::LimitedEncoder.encode([body_hash], limit: described_class::REQUEST_BODY_SIZE_LIMIT),
        headers: anything,
        open_timeout: 8.seconds,
        read_timeout: 8.seconds,
        write_timeout: 8.seconds
      ) do |_url, headers:, **|
        # Matches the NATS batch path: no per-request event-type header; the
        # type is carried per-element in the body.
        expect(headers).not_to have_key(described_class::EVENT_TYPE_HEADER_KEY)
        success_response
      end

      http_destination.deliver(batch_schema: true)
    end

    it 'returns the HTTP response and request size on the outcome', :aggregate_failures do
      response = instance_double(HTTParty::Response, code: 200, success?: true)
      sent_bodies = []
      allow(Gitlab::HTTP).to receive(:post) do |_url, body:, **|
        sent_bodies << body
        response
      end

      outcome = http_destination.deliver(batch_schema: true)

      expect(outcome.response).to eq(response)
      expect(outcome.details).to eq(body_bytes: sent_bodies.first.bytesize)
    end
  end

  describe '#build_headers' do
    subject(:headers) { http_destination.send(:build_headers) }

    context 'when config includes headers' do
      let(:custom_value) { 'Custom-Value' }
      let(:config_headers) { { 'X-Custom-Header' => custom_value } }

      before do
        destination.config["headers"] = {
          'X-Custom-Header' => {
            'value' => custom_value,
            'active' => true
          }
        }
      end

      it 'includes configured headers, streaming token and event type', :aggregate_failures do
        expect(headers).to include(config_headers)
        expect(headers[described_class::EVENT_TYPE_HEADER_KEY]).to eq(event_type)
        expect(headers[described_class::STREAMING_TOKEN_HEADER_KEY]).to eq(destination.secret_token)
      end

      context 'when header is explicitly inactive' do
        before do
          destination.config["headers"]['X-Custom-Header']['active'] = false
        end

        it 'excludes inactive headers but includes required headers' do
          expect(headers).not_to include(config_headers)
          expect(headers[described_class::EVENT_TYPE_HEADER_KEY]).to eq(event_type)
          expect(headers[described_class::STREAMING_TOKEN_HEADER_KEY]).to eq(destination.secret_token)
        end
      end

      context 'when multiple valid headers are configured' do
        before do
          destination.config["headers"] = {
            'X-Custom-Header-1' => {
              'value' => 'Value-1',
              'active' => true
            },
            'X-Custom-Header-2' => {
              'value' => 'Value-2',
              'active' => true
            }
          }
        end

        it 'includes all active headers' do
          expect(headers).to include(
            'X-Custom-Header-1' => 'Value-1',
            'X-Custom-Header-2' => 'Value-2'
          )
        end
      end
    end

    context 'when config has no headers' do
      before do
        destination.config['headers'] = nil
      end

      it 'includes event type header and streaming token' do
        expect(headers).to include(
          described_class::EVENT_TYPE_HEADER_KEY => event_type,
          described_class::STREAMING_TOKEN_HEADER_KEY => destination.secret_token
        )
      end
    end

    context 'when event type is empty' do
      let(:event_type) { '' }

      it 'does not include event type header but includes streaming token' do
        expect(headers).not_to include(described_class::EVENT_TYPE_HEADER_KEY)
        expect(headers).to include(described_class::STREAMING_TOKEN_HEADER_KEY => destination.secret_token)
      end
    end
  end
end
