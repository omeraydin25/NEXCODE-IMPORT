# frozen_string_literal: true

module UserSettings
  class MemoryController < UserSettings::ApplicationController
    before_action :ensure_page_available!

    feature_category :duo_agent_platform
    urgency :low

    def show
      @hide_search_settings = true
      @show_group_selector = ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

      if @show_group_selector
        @default_group = current_user.user_preference.duo_default_namespace_with_fallback
      elsif Current.organization && ::Organizations::OrganizationUser.member?(Current.organization, current_user)
        @organization = Current.organization
      end
    end

    private

    def ensure_page_available!
      render_404 unless ::Ai::UserMemory::SettingsPage.available_for?(current_user)
    end
  end
end
