# frozen_string_literal: true

module Onboarding
  # params of POST leads/gitlab_com/iterables
  class IterableParams < GitlabSubscriptions::PortalRequestParams
    contract :iterable_lead
  end
end
