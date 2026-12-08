# frozen_string_literal: true

module Layouts
  class StaticPanelComponent < ViewComponent::Base
    # The class names match app/assets/javascripts/panel_sidebar.js and layouts/panel_sidebar.scss.
    SIDEBAR_REMEMBERED_OPEN_CLASS = 'panel-sidebar-remembered-open'
    SIDEBAR_REMEMBERED_CLOSED_CLASS = 'panel-sidebar-remembered-closed'

    # @param [Hash] html_options
    # @param [Hash] container_options
    # @param [Hash] main_options
    # @param [Boolean] page_breadcrumbs_in_top_bar_feature_flag
    # @param [Hash] sidebar_options renders the panel sidebar, see PageLayoutHelper#panel_sidebar
    def initialize(
      html_options: {},
      container_options: {},
      main_options: {},
      page_breadcrumbs_in_top_bar_feature_flag: false,
      sidebar_options: nil
    )
      @html_options = html_options
      @container_options = container_options
      @main_options = main_options
      @page_breadcrumbs_in_top_bar_feature_flag = page_breadcrumbs_in_top_bar_feature_flag
      @sidebar_options = sidebar_options
    end

    renders_one :sidebar
    renders_one :sidebar_actions
    renders_one :header
    renders_one :actions
    renders_one :trailing_actions
    renders_one :before_body
    renders_one :body
    renders_one :after_body
    renders_one :footer

    private

    def panel_classes
      class_names(
        sidebar_state_class,
        'static-panel--headerless': @page_breadcrumbs_in_top_bar_feature_flag,
        'paneled-view--with-sidebar': render_sidebar?
      )
    end

    def panel_header_bar_classes
      class_names('without-breadcrumbs': @page_breadcrumbs_in_top_bar_feature_flag)
    end

    # @note PanelActionsPortal sets aria-label from data-label when it mounts actions
    def actions_landmark_attributes
      label = _('Page actions')

      has_actions = actions.to_s.present? || trailing_actions.to_s.present?

      { 'aria-label': (label if has_actions), data: { label: label } }
    end

    def render_sidebar?
      @sidebar_options.present?
    end

    # @note Without a class, CSS opens the sidebar on `xl` panels only
    def sidebar_state_class
      return unless render_sidebar?

      case helpers.cookies[PanelSidebarComponent.open_cookie(@sidebar_options.fetch(:storage_key))]
      when 'true' then SIDEBAR_REMEMBERED_OPEN_CLASS
      when 'false' then SIDEBAR_REMEMBERED_CLOSED_CLASS
      end
    end
  end
end
