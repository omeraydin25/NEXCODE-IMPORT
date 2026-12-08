# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Who an evaluation that no user asked for reports as.
    class EvaluationActor
      # @note TODO: decide who the production actor is, tracked on
      #   https://gitlab.com/gitlab-org/gitlab/-/work_items/639126.
      def self.for(organization_id)
        Users::Internal.in_organization(organization_id).admin_bot
      end
    end
  end
end
