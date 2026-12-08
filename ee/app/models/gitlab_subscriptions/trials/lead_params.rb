# frozen_string_literal: true

module GitlabSubscriptions
  module Trials
    # trial_user params of POST leads/gitlab_com/ultimates
    class LeadParams < PortalRequestParams
      contract :trial_lead
    end
  end
end
