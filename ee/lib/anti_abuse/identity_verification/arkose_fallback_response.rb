# frozen_string_literal: true

module AntiAbuse
  module IdentityVerification
    class ArkoseFallbackResponse < Data.define(:reason)
      def fallback?
        true
      end
    end
  end
end
