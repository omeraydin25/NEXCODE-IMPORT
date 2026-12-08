# frozen_string_literal: true

module Layouts
  class DetailLayout < Layouts::BaseLayout
    # @param [Boolean] sidebar_first puts the sidebar before the content in the DOM at every width,
    #   so it shows on top when the layout stacks
    # @param [String] sidebar_label accessible name of the sidebar landmark, defaults to "Sidebar"
    # @param [Boolean] sidebar_toggle adds a show/hide sidebar button to the panel header actions
    # @param [Boolean] keep_sidebar_when_stacked keeps the sidebar shown when it stacks under the content
    #   on narrow panels, and hides the toggle there
    def initialize(
      sidebar_first: false, sidebar_label: nil, sidebar_toggle: false, keep_sidebar_when_stacked: false,
      **base_options)
      super(**base_options)
      @sidebar_first = sidebar_first
      @sidebar_label = sidebar_label
      @sidebar_toggle = sidebar_toggle
      @keep_sidebar_when_stacked = keep_sidebar_when_stacked
    end

    renders_one :sidebar
    renders_one :widgets
    renders_one :activity

    private

    def before_render
      helpers.content_for(:static_panel_trailing_actions, sidebar_toggle) if sidebar_toggle?
    end

    def sidebar_toggle?
      @sidebar_toggle && sidebar?
    end

    def container_classes
      class_names(
        'gl-detail-layout-container-has-sidebar': sidebar?,
        'gl-detail-layout-container-collapsible': sidebar_toggle?,
        'gl-detail-layout-keep-sidebar-when-stacked': @keep_sidebar_when_stacked
      )
    end

    # @note Keep in sync with the sidebar toggle in detail_layout.vue
    def sidebar_toggle
      tag.div(class: sidebar_toggle_wrapper_classes) do
        safe_join([
          tag.span(class: 'gl-border-l gl-h-5'),
          render(Pajamas::ButtonComponent.new(
            category: :tertiary, size: :small, icon: 'sidebar-right', selected: true,
            button_options: sidebar_toggle_button_options
          ))
        ])
      end
    end

    def sidebar_toggle_wrapper_classes
      class_names('gl-flex gl-items-center gl-gap-3', 'gl-hidden @md/panel:gl-flex': @keep_sidebar_when_stacked)
    end

    def sidebar_toggle_button_options
      {
        class: 'js-detail-layout-sidebar-toggle has-tooltip',
        title: _('Hide sidebar'),
        'aria-label': _('Hide sidebar'),
        'aria-controls': sidebar_id,
        data: { html: 'true', placement: 'bottom', testid: 'detail-layout-sidebar-toggle' }
      }
    end

    def sidebar_id
      @sidebar_id ||= "detail-layout-sidebar-#{SecureRandom.hex(4)}"
    end

    # @note Keep in sync with the sidebar in detail_layout.vue
    def sidebar_attributes
      {
        id: sidebar_id,
        class: 'js-detail-layout-sidebar',
        tabindex: 0,
        'aria-label': @sidebar_label.presence || _('Sidebar'),
        data: { testid: 'detail-layout-sidebar' }
      }
    end
  end
end
