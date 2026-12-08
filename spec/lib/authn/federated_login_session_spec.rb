# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::FederatedLoginSession, feature_category: :system_access do
  describe '.from_session' do
    let(:session_id) { Rack::Session::SessionId.new('public-session-id') }
    let(:session) { instance_double(ActionDispatch::Request::Session, id: session_id) }

    it 'builds an actor from the hashed session id' do
      actor = described_class.from_session(session)

      expect(actor.flipper_id).to eq("FederatedLoginSession:#{session_id.private_id}")
      expect(actor.flipper_id).not_to include('public-session-id')
    end

    it 'returns nil without a session id' do
      allow(session).to receive(:id).and_return(nil)

      expect(described_class.from_session(session)).to be_nil
    end

    it 'returns nil without a session' do
      expect(described_class.from_session(nil)).to be_nil
    end
  end
end
