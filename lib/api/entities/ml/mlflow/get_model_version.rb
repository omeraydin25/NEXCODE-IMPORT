# frozen_string_literal: true

module API
  module Entities
    module Ml
      module Mlflow
        class GetModelVersion < Grape::Entity
          expose :itself, using: ::API::Entities::Ml::Mlflow::ModelVersion, as: :model_version
        end
      end
    end
  end
end
