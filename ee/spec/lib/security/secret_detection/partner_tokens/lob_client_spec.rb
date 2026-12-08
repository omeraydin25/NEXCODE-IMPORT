# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::LobClient, feature_category: :secret_detection do
  using RSpec::Parameterized::TableSyntax

  let(:client) { described_class.new }
  let(:valid_token) { "live_#{'a' * 35}" }
  let(:response) { instance_double(Net::HTTPResponse) }

  it_behaves_like 'a partner token client', http_method: :get

  describe '#verify_token' do
    context 'with vendor status mapping' do
      where(:status_code, :body, :predicate) do
        200 | '{"data":[]}'                                     | :active?
        401 | '{"error":{"code":"invalid_api_key"}}'            | :inactive?
        403 | '{"error":{"code":"invalid_api_key"}}'            | :inactive?
        401 | '{"error":{"code":"email_required"}}'             | :active?
        401 | '{"error":{"code":"payment_method_unverified"}}'  | :active?
        401 | '{"error":{"code":"unauthorized"}}'               | :unknown?
        403 | '{"error":{"code":"publishable_key_not_allowed"}}' | :unknown?
        401 | '{"error":"Unauthorized"}'                        | :unknown?
        401 | '[]'                                              | :unknown?
        401 | ''                                                | :unknown?
      end

      with_them do
        before do
          allow(response).to receive_messages(code: status_code.to_s, body: body)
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
        504 | described_class::NetworkError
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

    it 'sends the key as the basic auth username with an empty password' do
      sent_headers = nil
      allow(response).to receive_messages(code: '200', body: '{}')
      allow(Integrations::Clients::HTTP).to receive(:get) do |_url, headers:|
        sent_headers = headers
        response
      end

      client.verify_token(valid_token)

      expect(Base64.strict_decode64(sent_headers['Authorization'].delete_prefix('Basic '))).to eq("#{valid_token}:")
    end
  end
end
