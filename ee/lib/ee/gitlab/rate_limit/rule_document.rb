# frozen_string_literal: true

module EE
  module Gitlab
    module RateLimit
      module RuleDocument
        extend ActiveSupport::Concern

        class_methods do
          extend ::Gitlab::Utils::Override

          # @note EE files come after the CE ones, so they can add properties to
          #   a CE limiter and declare the EE-only limiters.
          # @return [Array<String>] the CE contract file paths, then the EE ones
          override :contract_files
          def contract_files
            super + Dir.glob(Rails.root.join('ee', ::Gitlab::RateLimit::RuleDocument::CONTRACT_DIR, '*.yaml').to_s)
          end
        end
      end
    end
  end
end
