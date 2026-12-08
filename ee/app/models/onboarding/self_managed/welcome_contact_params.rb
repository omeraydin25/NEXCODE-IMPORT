# frozen_string_literal: true

module Onboarding
  module SelfManaged
    # params of POST leads/self_managed/welcome_contacts
    class WelcomeContactParams < GitlabSubscriptions::PortalRequestParams
      contract :welcome_contact
    end
  end
end
