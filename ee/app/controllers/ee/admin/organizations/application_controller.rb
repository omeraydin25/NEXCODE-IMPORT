# frozen_string_literal: true

module EE
  module Admin
    module Organizations
      module ApplicationController
        extend ::Gitlab::Utils::Override

        private

        override :cohorts_tab_available?
        def cohorts_tab_available?
          super || ::Gitlab::Saas.feature_available?(:organization_admin_cohorts)
        end
      end
    end
  end
end
