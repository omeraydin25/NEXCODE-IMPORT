# frozen_string_literal: true

module DuoChatPanel
  class TrialPendingComponent < ViewComponent::Base
    private

    def data
      {
        testid: 'duo-chat-panel-trial-pending',
        trial_pending: 'true',
        auto_expand: 'false'
      }
    end
  end
end
