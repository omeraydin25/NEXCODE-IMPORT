# frozen_string_literal: true

module GitlabSubscriptions
  # params of POST leads/gitlab_com/hand_raises
  class HandRaiseLeadParams < PortalRequestParams
    contract :hand_raise_lead
  end
end
