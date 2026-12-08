# frozen_string_literal: true

module API
  module Entities
    module Security
      module SecretDetection
        class RawTokenResults < Grape::Entity
          expose :results, using: ::API::Entities::Security::SecretDetection::RawTokenResult,
            documentation: { is_array: true }
        end
      end
    end
  end
end
