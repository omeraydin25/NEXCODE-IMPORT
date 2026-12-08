# frozen_string_literal: true

namespace :iam do
  # Unnamed: only IAM Auth fetches it, so no Rails or JS code needs a path helper.
  get :jwks, to: '/jwks#iam_keys', as: nil

  resource :consent, only: [:show], controller: :consent do
    member do
      post :accept
      post :reject
    end
  end
end

namespace :federated do
  get :sign_in, to: 'sessions#new'
end
