# frozen_string_literal: true

module Admin
  module Organizations
    class CohortsController < Admin::Organizations::ApplicationController
      include Admin::CohortsActions

      before_action :ensure_cohorts_tab_available!

      def index
        @organization = ::Current.organization
        @cohorts = load_cohorts

        render 'admin/cohorts/index'
      end

      private

      def ensure_cohorts_tab_available!
        render_404 unless cohorts_tab_available?
      end

      def cohorts_organization
        ::Current.organization
      end
    end
  end
end
