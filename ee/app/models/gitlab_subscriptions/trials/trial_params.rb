# frozen_string_literal: true

module GitlabSubscriptions
  module Trials
    # params of POST trials/gitlab_com/ultimates
    class TrialParams < PortalRequestParams
      contract :trial
    end
  end
end
