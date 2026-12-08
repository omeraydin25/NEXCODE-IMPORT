# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::Slack::AppLevelToken, feature_category: :secret_detection do
  let(:valid_token) { "xapp-1-A0123456789-1234567890123-#{'a' * 64}" }

  it_behaves_like 'a Slack app token verifier', api_method: 'apps.connections.open'

  it 'returns inactive for invalid_auth' do
    response = instance_double(Net::HTTPResponse, code: '200', body: '{"ok":false,"error":"invalid_auth"}')
    allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)

    expect(described_class.new.verify_token(valid_token).status).to eq(:inactive)
  end

  # Socket Mode refuses a token without connections:write only after authenticating it.
  it 'returns active when the token lacks the scope' do
    response = instance_double(Net::HTTPResponse, code: '200', body: '{"ok":false,"error":"missing_scope"}')
    allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)

    expect(described_class.new.verify_token(valid_token).active?).to be(true)
  end
end
