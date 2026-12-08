# frozen_string_literal: true

namespace :user_settings do
  resources :active_sessions, only: [] do
    collection do
      get :saml
    end
  end

  resource :memory, only: [:show], controller: :memory
end
