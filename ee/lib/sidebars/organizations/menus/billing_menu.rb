# frozen_string_literal: true

module Sidebars # rubocop:disable Gitlab/BoundedContexts -- overridden class is not inside a bounded context namespace
  module Organizations
    module Menus
      class BillingMenu < ::Sidebars::Menu
        override :render?
        def render?
          ::Feature.enabled?(:interim_org_billing_ui, context.container) &&
            can?(context.current_user, :edit_billing, context.container) &&
            !::GitlabSubscriptions::OrganizationBilling.trialling?(context.container)
        end

        override :title
        def title
          s_('Organization|Billing')
        end

        override :sprite_icon
        def sprite_icon
          'credit-card'
        end

        override :pick_into_super_sidebar?
        def pick_into_super_sidebar?
          true
        end

        override :link
        def link
          billing_organization_path(context.container)
        end

        override :active_routes
        def active_routes
          { controller: 'organizations/billing' }
        end
      end
    end
  end
end
