# frozen_string_literal: true

module EE
  module Gitlab
    module Ai
      module SoftwareFactory
        extend ActiveSupport::Concern

        class_methods do
          extend ::Gitlab::Utils::Override

          override :available?
          def available?(container)
            super && container.duo_features_enabled == true &&
              ::Gitlab::Llm::StageCheck.available?(container, :ai_catalog)
          end
        end
      end
    end
  end
end
