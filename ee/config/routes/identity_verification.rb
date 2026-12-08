# frozen_string_literal: true

scope :users, module: :users, as: 'signup' do
  resource :identity_verification, controller: :registrations_identity_verification, only: :show do
    # Drawn once: polled with etag caching, whose key is the request path, so
    # the resource must have a single URL. See doc/development/polling.md.
    get :verification_state unless @organization_scoped_routes
    post :verify_email_code
    post :resend_email_code
    post :send_phone_verification_code
    post :verify_phone_verification_code
    post :verify_arkose_labs_session
    patch :toggle_phone_exemption
    get :arkose_labs_challenge
    get :verify_credit_card
    post :verify_credit_card_captcha
    get :success
    get :restricted
  end
end

scope '-', module: :users do
  resource :identity_verification, controller: :identity_verification, only: :show do
    # Drawn once: polled with etag caching, whose key is the request path, so
    # the resource must have a single URL. See doc/development/polling.md.
    get :verification_state unless @organization_scoped_routes
    post :send_phone_verification_code
    post :verify_phone_verification_code
    patch :toggle_phone_exemption
    get :verify_credit_card
    post :verify_credit_card_captcha
    get :success
  end
end
