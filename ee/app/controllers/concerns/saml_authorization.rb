# frozen_string_literal: true

module SamlAuthorization
  extend ActiveSupport::Concern

  private

  def authorize_read_saml_sso_setting!
    render_404 unless can?(current_user, :read_saml_sso_setting, group)
  end

  def authorize_update_saml_sso_setting!
    render_404 unless can?(current_user, :update_saml_sso_setting, group)
  end

  def authorize_reset_scim_token!
    render_404 unless can?(current_user, :reset_scim_token, group)
  end

  def check_group_saml_configured
    render_404 unless Gitlab::Auth::GroupSaml::Config.enabled?
  end

  def check_group_saml_provider_enabled!
    render_404 unless group.saml_provider&.enabled?
  end

  def require_top_level_group
    render_404 if group.subgroup?
  end
end
