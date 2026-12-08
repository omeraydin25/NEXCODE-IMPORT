# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sources::Workday::Client, feature_category: :value_stream_management do
  let(:integration) { build(:workday_integration) }
  let(:report_url) { integration.people_report_url }
  let(:access_token) { 'workday-access-token' }
  let(:token_response) { { status: 200, body: { access_token: access_token }.to_json } }
  let(:report_response) { { status: 200, body: fixture_file('workforce/workday/people_report.json', dir: 'ee') } }

  let!(:token_request) do
    stub_request(:post, integration.token_url)
      .with(
        basic_auth: [integration.client_id, integration.client_secret],
        body: { grant_type: 'refresh_token', refresh_token: integration.refresh_token }
      )
      .to_return(token_response)
  end

  let!(:report_request) do
    stub_request(:get, report_url)
      .with(headers: { 'Authorization' => "Bearer #{access_token}" })
      .to_return(report_response)
  end

  subject(:client) { described_class.new(integration) }

  describe '#report_entries' do
    it 'returns the entries of the report', :aggregate_failures do
      entries = client.report_entries(report_url)

      expect(entries.size).to eq(23)
      expect(entries.first).to eq(
        'Worker_ID' => '100001',
        'Full_Name' => 'Alex Rivera',
        'Work_Email' => 'arivera@example.com',
        'Supervisory_Org_ID' => 'SUP_ORG_0001'
      )
    end

    it 'exchanges the refresh token once for several reports' do
      units_request = stub_request(:get, integration.workforce_units_report_url)
        .to_return(status: 200, body: fixture_file('workforce/workday/workforce_units_report.json', dir: 'ee'))

      client.report_entries(report_url)
      client.report_entries(integration.workforce_units_report_url)

      expect(token_request).to have_been_requested.once
      expect(units_request).to have_been_requested.once
    end

    it 'limits the time and the size of a report and does not follow redirects' do
      expect(Gitlab::HTTP).to receive(:get)
        .with(report_url, a_hash_including(
          timeout: 300, open_timeout: 5, max_bytes: described_class::MAX_RESPONSE_SIZE, follow_redirects: false
        ))
        .and_call_original

      client.report_entries(report_url)
    end

    it 'passes the timeouts as plain integers, which is the only type the HTTP client is sure to apply' do
      expect(Gitlab::HTTP).to receive(:get).and_wrap_original do |original, url, options|
        expect(options.values_at(:timeout, :open_timeout).map(&:class)).to eq([Integer, Integer])

        original.call(url, options)
      end

      client.report_entries(report_url)
    end

    context 'with a shorter timeout' do
      subject(:client) { described_class.new(integration, timeout: 15.seconds) }

      it 'applies it to both requests', :aggregate_failures do
        expect(Gitlab::HTTP).to receive(:post).with(integration.token_url, a_hash_including(timeout: 15))
          .and_call_original
        expect(Gitlab::HTTP).to receive(:get).with(report_url, a_hash_including(timeout: 15)).and_call_original

        client.report_entries(report_url)
      end
    end

    context 'with a total timeout' do
      let(:now) { [100.0] }

      subject(:client) { described_class.new(integration, total_timeout: 20.seconds) }

      before do
        allow(Gitlab::Metrics::System).to receive(:monotonic_time) { now.first }
        client
      end

      it 'gives each request the time that is left', :aggregate_failures do
        now[0] = 102.5
        stub_request(:post, integration.token_url).to_return do
          now[0] = 116.5
          token_response
        end

        expect(Gitlab::HTTP).to receive(:post)
          .with(integration.token_url, a_hash_including(timeout: 17, open_timeout: 5)).and_call_original
        expect(Gitlab::HTTP).to receive(:get)
          .with(report_url, a_hash_including(timeout: 3, open_timeout: 3)).and_call_original

        client.report_entries(report_url)
      end

      it 'raises without a request when no time is left', :aggregate_failures do
        now[0] = 119.5

        expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::UnreachableError)
        expect(token_request).not_to have_been_requested
      end
    end

    describe '#authenticate' do
      it 'exchanges the refresh token without fetching a report', :aggregate_failures do
        expect(client.authenticate).to be_nil

        expect(token_request).to have_been_requested.once
        expect(report_request).not_to have_been_requested
      end

      it 'raises when the exchange fails' do
        stub_request(:post, integration.token_url).to_return(status: 401)

        expect { client.authenticate }.to raise_error(Workforce::Sources::Base::AuthenticationError)
      end
    end

    describe 'token exchange failures' do
      using RSpec::Parameterized::TableSyntax

      where(:token_response, :error) do
        { status: 400, body: '{"error":"invalid_grant"}' } | Workforce::Sources::Base::AuthenticationError
        { status: 401, body: '{"error":"invalid_client"}' } | Workforce::Sources::Base::AuthenticationError
        { status: 403, body: '' }                           | Workforce::Sources::Base::AuthenticationError
        { status: 500, body: '' }                           | Workforce::Sources::Base::UnreachableError
        { status: 302, headers: { 'Location' => 'https://other.example.com/token' } } |
          Workforce::Sources::Base::UnreachableError
        { status: 200, body: 'not json' }                   | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '[]' }                         | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '{}' }                         | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '{"access_token":["a"]}' }     | Workforce::Sources::Base::InvalidResponseError
      end

      with_them do
        it 'raises without fetching the report', :aggregate_failures do
          expect { client.report_entries(report_url) }.to raise_error(error)

          expect(report_request).not_to have_been_requested
        end
      end

      context 'when several reports are fetched' do
        let(:token_response) { { status: 401 } }

        it 'does not repeat the failed exchange', :aggregate_failures do
          2.times do
            expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::AuthenticationError)
          end

          expect(token_request).to have_been_requested.once
        end
      end
    end

    describe 'report failures' do
      using RSpec::Parameterized::TableSyntax

      where(:report_response, :error) do
        { status: 401, body: '' }                   | Workforce::Sources::Base::AuthenticationError
        { status: 403, body: '' }                   | Workforce::Sources::Base::AuthenticationError
        { status: 404, body: '' }                   | Workforce::Sources::Base::UnreachableError
        { status: 500, body: '' }                   | Workforce::Sources::Base::UnreachableError
        { status: 302, headers: { 'Location' => 'https://other.example.com/people' } } |
          Workforce::Sources::Base::UnreachableError
        { status: 200, body: '' }                   | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '<html></html>' }      | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '[]' }                 | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '{}' }                 | Workforce::Sources::Base::InvalidResponseError
        { status: 200, body: '{"Report_Entry":{}}' } | Workforce::Sources::Base::InvalidResponseError
      end

      with_them do
        it { expect { client.report_entries(report_url) }.to raise_error(error) }
      end
    end

    describe 'connection failures' do
      it 'raises when the token endpoint times out' do
        stub_request(:post, integration.token_url).to_timeout

        expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::UnreachableError)
      end

      it 'raises when the report cannot be reached' do
        stub_request(:get, report_url).to_raise(Errno::ECONNREFUSED)

        expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::UnreachableError)
      end

      it 'raises when the report is larger than the limit' do
        stub_const("#{described_class}::MAX_RESPONSE_SIZE", 100)

        expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::ResponseTooLargeError)
      end

      it 'raises when the report resolves to a local address', :aggregate_failures do
        stub_application_setting(allow_local_requests_from_web_hooks_and_services: false)
        WebMock.reset!
        stub_request(:post, integration.token_url).to_return(token_response)

        expect { client.report_entries('https://127.0.0.1/people') }
          .to raise_error(Workforce::Sources::Base::UnreachableError)
      end

      it 'raises when a URL is blank or malformed', :aggregate_failures do
        expect { client.report_entries(nil) }.to raise_error(Workforce::Sources::Base::UnreachableError)
        expect { client.report_entries('not a url') }.to raise_error(Workforce::Sources::Base::UnreachableError)
      end
    end

    describe 'secrets', :aggregate_failures do
      let(:secrets) { [integration.client_secret, integration.refresh_token, access_token, 'workday.example.com'] }

      where(:token_response, :report_response) do
        [
          [{ status: 401, body: '{"error":"invalid_client"}' }, { status: 200, body: '{}' }],
          [{ status: 200, body: 'not json' }, { status: 200, body: '{}' }],
          [{ status: 200, body: '{"access_token":"workday-access-token"}' }, { status: 403, body: '' }],
          [{ status: 200, body: '{"access_token":"workday-access-token"}' }, { status: 200, body: 'not json' }]
        ]
      end

      with_them do
        it 'keeps them out of the error and the logs' do
          logged = []
          loggers = [Gitlab::AppJsonLogger, Gitlab::AppLogger, Gitlab::IntegrationsLogger]

          loggers.product(%i[debug info warn error]).each do |logger, level|
            allow(logger).to receive(level) { |*args, **kwargs| logged << (args.to_s + kwargs.to_s) }
          end

          allow(Gitlab::ErrorTracking).to receive(:log_exception) do |exception, **extra|
            logged << (exception.message + extra.to_s)
          end

          expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::Error) do |error|
            expect(error.message).not_to include(*secrets)
            expect(error.cause&.message.to_s).not_to include(*secrets)
          end

          expect(logged.join).not_to include(*secrets)
        end
      end

      it 'keeps them out of the logs when the connection fails' do
        stub_request(:get, report_url).to_raise(Errno::ECONNREFUSED)
        logged = []

        allow(Gitlab::ErrorTracking).to receive(:log_exception) do |exception, **extra|
          logged << (exception.message + extra.to_s)
        end

        expect { client.report_entries(report_url) }.to raise_error(Workforce::Sources::Base::UnreachableError)

        expect(logged).not_to be_empty
        expect(logged.join).not_to include(integration.client_secret, integration.refresh_token, access_token)
      end
    end
  end
end
