# frozen_string_literal: true

module GitlabSubscriptions
  module SelfManaged
    # params of POST trials/self_managed/ultimates
    class TrialParams < PortalRequestParams
      contract :self_managed_trial
    end
  end
end
