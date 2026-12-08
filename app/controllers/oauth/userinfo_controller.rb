# frozen_string_literal: true

module Oauth
  class UserinfoController < Doorkeeper::OpenidConnect::UserinfoController
    include ::Gitlab::EndpointAttributes
    include Oauth::IamTokenAuthenticatable

    feature_category :system_access
  end
end
