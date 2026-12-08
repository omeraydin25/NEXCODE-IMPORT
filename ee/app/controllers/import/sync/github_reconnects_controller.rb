# frozen_string_literal: true

module Import
  module Sync
    # Finishes the GitHub authorization started from the GitHub updates settings to reconnect a disconnected project.
    class GithubReconnectsController < ApplicationController
      feature_category :importers
      urgency :low

      def callback
        reconnect = session.delete(::Projects::Import::Sync::GithubUpdatesController::RECONNECT_SESSION_KEY).to_h
        project = Project.find_by_id(reconnect['project_id'])
        return render_404 unless project && can?(current_user, :update_github_update, project)

        repository = project.import_sync_repository
        return render_404 unless repository

        if impersonation_in_progress? && ::Feature.enabled?(:github_import_reuse_user_credential, project)
          return redirect_to_settings(project, alert: impersonation_message)
        end

        token = authorized_token(reconnect)
        return redirect_to_settings(project, alert: reconnect_failed_message) unless token

        response = Github::Oauth::ReconnectService.new(repository, current_user: current_user, token: token).execute

        if response.success?
          redirect_to_settings(
            project, notice: s_('GithubUpdatesSettings|GitHub is reconnected. GitLab is checking GitHub for changes.')
          )
        elsif response.reason == :account_mismatch
          redirect_to_settings(project, alert: account_mismatch_message(repository))
        else
          redirect_to_settings(project, alert: reconnect_failed_message)
        end
      end

      private

      def authorized_token(reconnect)
        return unless valid_state?(reconnect['state']) && callback_params[:code].present?

        oauth_client = ::Gitlab::GithubImport::OauthClient.build
        return unless oauth_client

        oauth_client.auth_code.get_token(callback_params[:code], code_verifier: reconnect['code_verifier'])
      rescue ::OAuth2::Error, ::Faraday::Error
        nil
      end

      def valid_state?(state)
        state.present? && callback_params[:state].present? &&
          ActiveSupport::SecurityUtils.secure_compare(state, callback_params[:state])
      end

      def callback_params
        params.permit(:state, :code)
      end

      def redirect_to_settings(project, **flash)
        redirect_to project_settings_repository_path(project, anchor: 'github-updates'), **flash
      end

      def account_mismatch_message(repository)
        format(
          s_('GithubUpdatesSettings|Authorize the GitHub account %{login} that set up these updates, then try again.'),
          login: repository.provider_account_login
        )
      end

      def impersonation_message
        s_('GithubUpdatesSettings|Stop impersonating this user to reconnect GitHub.')
      end

      def reconnect_failed_message
        s_("GithubUpdatesSettings|GitLab couldn't reconnect GitHub. Try again.")
      end
    end
  end
end
