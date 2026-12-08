# frozen_string_literal: true

module Badges
  class UpdateService < Badges::BaseService
    # returns the updated badge
    def execute(badge)
      badge.update(params) if params.present?

      badge
    end
  end
end
