# frozen_string_literal: true

module Gitlab
  module EventStore
    module Subscriptions
      class AuthzSubscriptions < BaseSubscriptions
        def register
          store.subscribe ::Authz::OauthApplicationGranularScopes::ProcessTransferEventsWorker,
            to: ::Groups::GroupTransferedEvent
          store.subscribe ::Authz::OauthApplicationGranularScopes::ProcessTransferEventsWorker,
            to: ::Projects::ProjectTransferedEvent
        end
      end
    end
  end
end
