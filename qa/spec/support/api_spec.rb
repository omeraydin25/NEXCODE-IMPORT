# frozen_string_literal: true

module QA
  RSpec.describe QA::Support::API do
    include QA::Support::Helpers::StubEnv

    describe ".masked_parsed_response" do
      let(:response) { Struct.new(:body).new('{ "secret": "foobar", "name": "gitlab" }') }

      it 'calls Masker to mask secrets' do
        expect(QA::Support::Helpers::Masker).to receive(:mask)
          .with(
            JSON.parse(response.body, symbolize_names: true),
            by_key: [:secret]
          )

        described_class.masked_parsed_response(response, mask_by_key: [:secret])
      end

      it 'accepts a single secret key' do
        expect(QA::Support::Helpers::Masker).to receive(:mask)
          .with(
            JSON.parse(response.body, symbolize_names: true),
            by_key: ['secret']
          )

        described_class.masked_parsed_response(response, mask_by_key: 'secret')
      end
    end

    describe ".get", :aggregate_failures do
      let(:url) { "https://gitlab.test/api/v4/groups?private_token=secret" }
      let(:throttled) { instance_double(RestClient::Response, code: 429, headers: { retry_after: retry_after }) }
      let(:ok) { instance_double(RestClient::Response, code: 200, headers: {}) }

      before do
        allow(QA::Runtime::Logger).to receive(:warn)
        allow(described_class).to receive(:sleep)
      end

      context "when Retry-After exceeds the maximum wait" do
        let(:retry_after) { "86400" }

        before do
          allow(RestClient::Request).to receive(:execute).and_return(throttled)
        end

        it "raises without sleeping and reports the url, status and Retry-After" do
          expect { described_class.get(url) }.to raise_error(
            described_class::TooManyRequestsError,
            %r{429 .* for https://gitlab.test/api/v4/groups\?private_token=\[\*\*\*\*\] \(Retry-After: "86400"\)}
          )
          expect(described_class).not_to have_received(:sleep)
          expect(RestClient::Request).to have_received(:execute).once
        end

        it "waits when the maximum is raised with QA_MAX_RETRY_AFTER_SECONDS" do
          stub_env("QA_MAX_RETRY_AFTER_SECONDS", "86400")
          allow(RestClient::Request).to receive(:execute).and_return(throttled, ok)

          expect(described_class.get(url).code).to eq(200)
          expect(described_class).to have_received(:sleep).with(86400)
        end
      end

      context "when Retry-After is within the maximum wait" do
        let(:retry_after) { "60" }

        before do
          allow(RestClient::Request).to receive(:execute).and_return(throttled, ok)
        end

        it "logs the url, waits for Retry-After and retries" do
          expect(described_class.get(url).code).to eq(200)
          expect(described_class).to have_received(:sleep).with(60)
          expect(QA::Runtime::Logger).to have_received(:warn)
            .with(%r{for https://gitlab.test/api/v4/groups.*Waiting for 60 seconds})
        end
      end

      context "when Retry-After is missing" do
        let(:retry_after) { nil }

        before do
          allow(RestClient::Request).to receive(:execute).and_return(throttled, ok)
        end

        it "waits for the 60 second fallback" do
          expect(described_class.get(url).code).to eq(200)
          expect(described_class).to have_received(:sleep).with(60)
        end
      end
    end
  end
end
