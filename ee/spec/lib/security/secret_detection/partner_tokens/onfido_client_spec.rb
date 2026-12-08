# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::OnfidoClient, feature_category: :secret_detection do
  using RSpec::Parameterized::TableSyntax

  let(:client) { described_class.new }
  let(:valid_token) { "api_live.#{'a' * 11}.#{'a' * 32}" }
  let(:response) { instance_double(Net::HTTPResponse) }

  it_behaves_like 'a partner token client', http_method: :get

  describe '#verify_token' do
    context 'with vendor status mapping' do
      where(:status_code, :predicate) do
        200 | :active?
        401 | :inactive?
      end

      with_them do
        before do
          allow(response).to receive_messages(code: status_code.to_s, body: '{}')
          allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)
        end

        it 'classifies the token' do
          expect(client.verify_token(valid_token).public_send(predicate)).to be(true)
        end
      end
    end

    context 'with rate limiting and service errors' do
      where(:status_code, :error_class) do
        429 | described_class::RateLimitError
        500 | described_class::NetworkError
      end

      with_them do
        before do
          allow(response).to receive_messages(code: status_code.to_s, body: '')
          allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)
        end

        it 'raises the appropriate error' do
          expect { client.verify_token(valid_token) }.to raise_error(error_class, /#{status_code}/)
        end
      end
    end

    context 'with a regional token' do
      where(:prefix, :host) do
        'api_live.'    | 'https://api.eu.onfido.com'
        'api_live_us.' | 'https://api.us.onfido.com'
        'api_live_ca.' | 'https://api.ca.onfido.com'
      end

      with_them do
        let(:token) { "#{prefix}#{'a' * 11}.#{'a' * 32}" }

        it 'sends the token to its own region' do
          allow(response).to receive_messages(code: '200', body: '{}')
          expect(Integrations::Clients::HTTP).to receive(:get)
            .with("#{host}/v3.6/applicants?per_page=1",
              headers: hash_including('Authorization' => "Token token=#{token}"))
            .and_return(response)

          client.verify_token(token)
        end
      end
    end

    it 'returns unknown without a request for a region it has no host for', :aggregate_failures do
      allow(Integrations::Clients::HTTP).to receive(:get)

      expect(client.verify_token("api_live_xx.#{'a' * 11}.#{'a' * 32}").unknown?).to be(true)
      expect(Integrations::Clients::HTTP).not_to have_received(:get)
    end
  end
end
