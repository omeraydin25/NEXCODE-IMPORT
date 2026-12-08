# frozen_string_literal: true

module Sidebars
  module Explore
    module Menus
      class AnalyticsDashboardsMenu < ::Sidebars::Menu
        override :link
        def link
          return explore_gitlab_intelligence_path if Feature.enabled?(:explore_gitlab_intelligence, current_user)

          explore_analytics_dashboards_path
        end

        override :title
        def title
          s_('Analytics|GitLab Intelligence')
        end

        override :sprite_icon
        def sprite_icon
          'chart'
        end

        override :render?
        def render?
          Feature.enabled?(:explore_analytics_dashboards, current_user)
        end

        override :active_routes
        def active_routes
          { controller: ['explore/analytics_dashboards', 'explore/gitlab_intelligence'] }
        end
      end
    end
  end
end
