# frozen_string_literal: true

module Layouts
  # The sidebar that Layouts::StaticPanelComponent renders next to its header and content.
  class PanelSidebarComponent < ViewComponent::Base
    # The widths reach the resizer through data attributes, see app/assets/javascripts/panel_sidebar.js
    # Same as $right-sidebar-width in app/assets/stylesheets/framework/variables.scss
    DEFAULT_WIDTH = 290
    MIN_WIDTH = 200
    MAX_WIDTH = 600

    # @param [String] storage_key
    # @return [String] the name of the cookie that remembers the open state
    def self.open_cookie(storage_key)
      "#{storage_key}_open"
    end

    # @param [String] label names the sidebar landmark
    # @param [String] title shown in the header, next to the close button
    # @param [String] storage_key prefix of the cookies that remember the width and open state
    # @param [Integer] min_width the narrowest width in pixels, MIN_WIDTH by default
    def initialize(label:, storage_key:, title: nil, min_width: nil)
      @label = label
      @title = title
      @storage_key = storage_key
      @min_width = min_width || MIN_WIDTH
    end

    renders_one :actions
    renders_one :body

    private

    attr_reader :label, :title, :min_width

    def nav_attributes
      {
        style: "--panel-sidebar-width: #{width}px",
        'aria-label': label,
        data: { open_storage_key: self.class.open_cookie(@storage_key), testid: 'panel-sidebar' }
      }
    end

    def resizer_data
      {
        storage_key: width_cookie,
        width: width,
        default_width: DEFAULT_WIDTH,
        min_width: min_width,
        max_width: MAX_WIDTH
      }
    end

    def width_cookie
      "#{@storage_key}_width"
    end

    def width
      stored_width = Integer(helpers.cookies[width_cookie].to_s, exception: false)
      return DEFAULT_WIDTH unless stored_width

      stored_width.clamp(min_width, MAX_WIDTH)
    end
  end
end
