# frozen_string_literal: true

module EE
  module DashboardController
    extend ActiveSupport::Concern

    prepended do
      before_action only: :work_items do
        push_frontend_feature_flag(:work_item_status_on_dashboard, current_user)
      end

      before_action only: [:duo_home] do
        not_found unless helpers.duo_home_available?
      end

      feature_category :navigation, [:duo_home]
    end

    # Defined in EE with its route, so a FOSS build carries no unrouted action.
    def duo_home
      @no_container = true
    end
  end
end
