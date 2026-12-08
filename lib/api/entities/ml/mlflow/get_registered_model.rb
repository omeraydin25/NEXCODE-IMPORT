# frozen_string_literal: true

module API
  module Entities
    module Ml
      module Mlflow
        class GetRegisteredModel < Grape::Entity
          expose :itself, using: ::API::Entities::Ml::Mlflow::RegisteredModel, as: :registered_model
        end
      end
    end
  end
end
