# frozen_string_literal: true

module Mcp
  module Tools
    module Security
      module RateLimited
        extend ActiveSupport::Concern

        included do
          rate_limit :mcp_security_read
        end

        private

        def rate_limit_enabled?
          Feature.enabled?(:mcp_security_rate_limits, current_user)
        end
      end
    end
  end
end
