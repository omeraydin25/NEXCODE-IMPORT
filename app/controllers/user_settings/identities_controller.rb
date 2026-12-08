# frozen_string_literal: true

module UserSettings
  class IdentitiesController < ApplicationController
    include AcceptsIamLoginChallenge

    feature_category :system_access

    before_action :verify_state, only: [:new]
    before_action :assign_variables_from_session
    before_action :verify_session_variables
    before_action :verify_intended_user

    helper_method :cancel_identity_link_path

    def new
      # rubocop:disable CodeReuse/ActiveRecord -- Specific use-case
      @identity = current_user.identities
                              .with_extern_uid(@provider, @extern_uid)
                              .first_or_initialize(extern_uid: @extern_uid)
      # rubocop:enable CodeReuse/ActiveRecord

      if @identity.persisted?
        delete_session_variables
        return redirect_to after_identity_link_path, notice: _('Identity already exists')
      end

      render layout: 'devise'
    end

    def create
      identity = current_user.identities.new(provider: @provider, extern_uid: @extern_uid)
      notice = if identity.save
                 _('Authentication method updated')
               else
                 format(_('Error linking identity: %{errors}'), errors: identity.errors.full_messages.to_sentence)
               end

      delete_session_variables
      redirect_to after_identity_link_path, notice: notice
    end

    private

    def verify_state
      render_403 unless session[:identity_link_state] == params.permit(:state)[:state]
    end

    def assign_variables_from_session
      @provider = session[:identity_link_provider]
      @extern_uid = session[:identity_link_extern_uid]
    end

    def verify_session_variables
      return if @provider && @extern_uid

      delete_session_variables
      redirect_to profile_two_factor_auth_path,
        notice: _('Error linking identity: Provider and Extern UID must be in the session.')
    end

    def verify_intended_user
      intended_user_id = session[:identity_link_user_id]
      return if intended_user_id.blank?
      return if current_user.id == intended_user_id

      delete_session_variables
      render_403
    end

    def delete_session_variables
      session.delete(:identity_link_state)
      session.delete(:identity_link_provider)
      session.delete(:identity_link_extern_uid)
      session.delete(:identity_link_user_id)
    end

    def after_identity_link_path
      iam_login_challenge_redirect_path(current_user) || profile_two_factor_auth_path
    end

    # @note A signed-in user who opens the sign-in URL with the challenge gets it accepted by SessionsController.
    def cancel_identity_link_path
      challenge_params = pending_login_challenge_params
      return profile_two_factor_auth_path if challenge_params.empty?

      new_user_session_path(challenge_params)
    end

    # @note False, since this controller signs nobody in.
    def known_sign_in_check_pending?
      false
    end
  end
end
