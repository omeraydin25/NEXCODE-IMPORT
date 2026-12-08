# frozen_string_literal: true

module Sidebars # rubocop:disable Gitlab/BoundedContexts -- Existing module
  module UserSettings
    module Menus
      class MemoryMenu < ::Sidebars::Menu
        override :link
        def link
          user_settings_memory_path
        end

        override :title
        def title
          s_('DuoUserMemory|Memory')
        end

        override :sprite_icon
        def sprite_icon
          'bookmark'
        end

        override :render?
        def render?
          ::Ai::UserMemory::SettingsPage.available_for?(context.current_user)
        end

        override :active_routes
        def active_routes
          { controller: :memory }
        end
      end
    end
  end
end
