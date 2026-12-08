# frozen_string_literal: true

module Layouts
  # The sidebar belongs to the static panel, so the preview renders a panel with one.
  # The examples set or clear the cookie that remembers the open state.
  class PanelSidebarPreview < ViewComponent::Preview
    layout 'lookbook/panel_sidebar'

    # @param sidebar_label text
    def default(sidebar_label: 'Docs')
      render_panel(sidebar_label: sidebar_label)
    end

    # @param sidebar_label text
    def collapsed(sidebar_label: 'Docs')
      render_panel(sidebar_label: sidebar_label, collapsed: true)
    end

    # @param sidebar_label text
    def with_sidebar_actions(sidebar_label: 'Docs')
      render_panel(sidebar_label: sidebar_label, sidebar_actions: true)
    end

    private

    def render_panel(sidebar_label:, sidebar_actions: false, collapsed: false)
      render_with_template(template: 'panel_sidebar_preview/default', locals: {
        sidebar_label: sidebar_label,
        sidebar_actions: sidebar_actions,
        collapsed: collapsed
      })
    end
  end
end
