# frozen_string_literal: true

# Accepts the IAM login challenge that SessionsController#new stores in the session,
# so the OAuth flow returns to the client after any kind of sign-in.
module AcceptsIamLoginChallenge
  private

  # @note Returns nil when no challenge is pending or IAM fails to accept it, so the caller's default path applies.
  def iam_login_challenge_redirect_path(user)
    return unless iam_login_enabled? && session[:login_challenge].present?
    return hold_login_challenge_for_identity_link(user) if identity_link_pending?

    challenge = session.delete(:login_challenge)
    client_id = session.delete(:login_challenge_client_id)
    result = Authn::IamService::AcceptLoginChallengeService.new(
      challenge: challenge, user: user, client_id: client_id, signed_in_at: held_sign_in_time
    ).execute

    unless result.success?
      flash[:alert] = _('An error occurred. Please try again.')
      return
    end

    return reauthenticate_for_login_challenge(challenge, client_id) if result.payload[:reauthenticate]

    result.payload[:redirect_to]
  end

  # @note Signs the user out like the reauthenticate_resource_owner block in
  #   config/initializers/doorkeeper_openid_connect.rb, but resets the whole session, so admin mode and
  #   impersonation do not pass to the next sign-in.
  def reauthenticate_for_login_challenge(challenge, client_id)
    # The after_action check finds no user after the sign-out.
    verify_known_sign_in if known_sign_in_check_pending?
    # Also locks warden, so a later current_user call cannot sign the user in again from the
    # credentials still on this request.
    sign_out_all_scopes
    new_user_session_path({ login_challenge: challenge, client_id: client_id }.compact)
  end

  # @note SessionsController#new clears a challenge that the sign-in URL does not carry.
  def pending_login_challenge_params
    return {} unless iam_login_enabled? && session[:login_challenge].present?

    { login_challenge: session[:login_challenge], client_id: session[:login_challenge_client_id] }.compact
  end

  # @note Keeps the pending challenge on the URL, so a retry after a failed sign-in can still accept it.
  def new_user_session_path_with_login_challenge
    new_user_session_path(pending_login_challenge_params)
  end

  # @note Returns nil, so the sign-in continues to the identity link page. That page accepts on a later
  #   request, when current_sign_in_at in the database can be up to an hour old, so the sign-in time this
  #   request recorded is kept in the session.
  def hold_login_challenge_for_identity_link(user)
    session[:login_challenge_signed_in_at] = (user.current_sign_in_at || Time.current).iso8601(6)
    nil
  end

  def held_sign_in_time
    value = session.delete(:login_challenge_signed_in_at)
    Time.iso8601(value) if value.is_a?(String)
  rescue ArgumentError
    nil
  end

  # @note UserSettings::IdentitiesController accepts it after Authorize. Cancel accepts it in SessionsController#new.
  #   The challenge is held once, since user_return_to can be stale or outlive the sign-in on JSON requests.
  def identity_link_pending?
    session[:identity_link_state].present? &&
      session[:login_challenge_signed_in_at].nil? &&
      session[:user_return_to].to_s.start_with?(new_user_settings_identities_path)
  end

  # @note Tells whether the verify_known_sign_in after_action covers this action. Overridden when it runs
  #   only for some actions.
  def known_sign_in_check_pending?
    true
  end

  def iam_login_enabled?
    Feature.enabled?(:iam_svc_login, :instance) &&
      Authn::IamAuthService.enabled?
  end
end
