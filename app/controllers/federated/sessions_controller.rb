# frozen_string_literal: true

module Federated
  class SessionsController < ApplicationController
    include OneTrustCSP

    skip_before_action :authenticate_user!

    before_action :ensure_federated_login_enabled!
    before_action :redirect_signed_in_user
    before_action :allow_cross_cell_session_overwrite
    before_action :init_preferred_language

    layout 'devise'

    feature_category :system_access
    urgency :low

    def new; end

    private

    def ensure_federated_login_enabled!
      render_404 unless Feature.enabled?(:iam_federated_login, :instance)
    end

    def redirect_signed_in_user
      redirect_to root_path if current_user
    end

    # @note The cell that renders the buttons must own the session, or their CSRF token is never stored.
    def allow_cross_cell_session_overwrite
      Gitlab::Middleware::PreventCrossCellSessionOverwrite.allow_overwrite!(request)
    end
  end
end
