# frozen_string_literal: true

module Groups
  module Settings
    class SlacksController < Groups::ApplicationController
      # rubocop:disable Rails/LexicallyScopedActionFilter -- destroy is defined in Integrations::SlackControllerSettings
      before_action :authorize_update_integration!, except: :destroy
      before_action :authorize_delete_integration!, only: :destroy
      # rubocop:enable Rails/LexicallyScopedActionFilter

      include ::Integrations::SlackControllerSettings

      layout 'group_settings'

      private

      def integration
        @integration ||= Integrations::GitlabSlackApplication.for_group(group).first
      end

      def redirect_to_integration_page
        redirect_to edit_group_settings_integration_path(
          group, integration || Integrations::GitlabSlackApplication.for_group(group).new
        )
      end

      def installation_params
        params.permit(:code)
      end

      def installation_service
        Integrations::SlackInstallation::GroupService.new(
          group, current_user: current_user, params: installation_params
        )
      end
    end
  end
end

Groups::Settings::SlacksController.prepend_mod
