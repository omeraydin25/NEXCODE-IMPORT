# frozen_string_literal: true

# The verdict logic lives on Slack::Base; each including spec supplies `valid_token` and the method
# its token type calls.
RSpec.shared_examples 'a Slack app token verifier' do |api_method:|
  let(:client) { described_class.new }
  let(:response) { instance_double(Net::HTTPResponse) }

  it_behaves_like 'a partner token client', http_method: :post

  describe '#verify_token' do
    using RSpec::Parameterized::TableSyntax

    context 'with a 200 that carries the verdict in the body' do
      where(:body, :status) do
        '{"ok":true}'                             | :active
        '{"ok":false,"error":"account_inactive"}' | :inactive
        '{"ok":false,"error":"token_revoked"}'    | :inactive
        '{"ok":false,"error":"token_expired"}'    | :inactive
        '{"ok":false,"error":"internal_error"}'   | :unknown
        '[]'                                      | :unknown
      end

      with_them do
        before do
          allow(response).to receive_messages(code: '200', body: body)
          allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)
        end

        it 'classifies the token' do
          expect(client.verify_token(valid_token).status).to eq(status)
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
          allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)
        end

        it 'raises the appropriate error' do
          expect { client.verify_token(valid_token) }.to raise_error(error_class, /#{status_code}/)
        end
      end
    end

    it 'posts the token as a bearer credential to its own method' do
      allow(response).to receive_messages(code: '200', body: '{"ok":true}')
      expect(Integrations::Clients::HTTP).to receive(:post)
        .with("https://slack.com/api/#{api_method}", body: anything,
          headers: hash_including('Authorization' => "Bearer #{valid_token}"))
        .and_return(response)

      client.verify_token(valid_token)
    end

    it 'reports the vendor as the partner, not the token type' do
      allow(response).to receive_messages(code: '200', body: '{"ok":true}')
      allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)

      expect(client.verify_token(valid_token).metadata[:partner]).to eq('SLACK')
    end
  end
end
