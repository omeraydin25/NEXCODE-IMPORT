# frozen_string_literal: true

module Authn
  # Feature flag actor for the federated_oidc_rollout_* flags. It uses Rack's hashed
  # session id, so a visitor keeps one button across refreshes and no cookie value
  # reaches Flipper.
  class FederatedLoginSession
    attr_reader :flipper_id

    # @param session [ActionDispatch::Request::Session, nil]
    # @return [Authn::FederatedLoginSession, nil] nil when the session has no id yet
    def self.from_session(session)
      private_id = session&.id.try(:private_id)
      new(private_id) if private_id.present?
    end

    # @param private_id [String] the session's hashed id
    def initialize(private_id)
      @flipper_id = "FederatedLoginSession:#{private_id}"
    end
  end
end
