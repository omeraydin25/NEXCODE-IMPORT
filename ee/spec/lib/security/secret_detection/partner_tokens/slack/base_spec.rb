# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::Slack::Base, feature_category: :secret_detection do
  let(:token) { 'not-a-real-token' }

  context 'when a subclass does not define api_method' do
    let(:verifier) { Class.new(described_class).new }

    it 'raises before calling Slack' do
      expect(Integrations::Clients::HTTP).not_to receive(:post)

      expect { verifier.verify_token(token) }
        .to raise_error(NotImplementedError, 'Subclasses must implement api_method')
    end
  end

  context 'when a subclass does not define live_token_errors' do
    let(:verifier) do
      Class.new(described_class) do
        private

        def api_method
          'apps.connections.open'
        end
      end.new
    end

    it 'raises when Slack returns an error that is not a dead-token error' do
      response = instance_double(Net::HTTPResponse, code: '200', body: '{"ok":false,"error":"missing_scope"}')
      allow(Integrations::Clients::HTTP).to receive(:post).and_return(response)

      expect { verifier.verify_token(token) }
        .to raise_error(NotImplementedError, 'Subclasses must implement live_token_errors')
    end
  end
end
