# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::Slack::AppConfigurationToken,
  feature_category: :secret_detection do
  let(:valid_token) { "xoxe.xoxp-1-#{'a' * 166}" }
  let(:response) { instance_double(Net::HTTPResponse) }

  it_behaves_like 'a Slack app token verifier', api_method: 'apps.manifest.validate'

  # Authentication precedes validation, so a rejected manifest still means the token was accepted.
  it 'returns active when Slack rejects the manifest' do
    allow(response).to receive_messages(code: '200', body: '{"ok":false,"error":"invalid_manifest"}')
    allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)

    expect(described_class.new.verify_token(valid_token).active?).to be(true)
  end

  it 'returns unknown for invalid_auth, which this method also returns for a disallowed IP' do
    allow(response).to receive_messages(code: '200', body: '{"ok":false,"error":"invalid_auth"}')
    allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)

    expect(described_class.new.verify_token(valid_token).status).to eq(:unknown)
  end

  it 'sends the manifest as a JSON string with a display name, the shape Slack documents', :aggregate_failures do
    sent_body = nil
    allow(response).to receive_messages(code: '200', body: '{"ok":true}')
    allow(Integrations::Clients::HTTP).to receive(:post) do |_url, body:, **|
      sent_body = body
      response
    end

    described_class.new.verify_token(valid_token)

    manifest = ::Gitlab::Json.safe_parse(sent_body)['manifest']
    expect(manifest).to be_a(String)
    expect(::Gitlab::Json.safe_parse(manifest).dig('display_information', 'name')).to be_present
  end
end
