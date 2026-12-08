# frozen_string_literal: true

class Explore::ApplicationController < ApplicationController
  skip_before_action :authenticate_user!, unless: :public_visibility_restricted?

  layout 'explore'

  private

  def check_explore_listing_rate_limit!
    return unless Feature.enabled?(:explore_listing_rate_limit, current_user)

    check_rate_limit_by_user_or_ip!(:explore_listing_web)
  end
end
