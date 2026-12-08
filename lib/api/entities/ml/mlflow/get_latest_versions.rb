# frozen_string_literal: true

module API
  module Entities
    module Ml
      module Mlflow
        class GetLatestVersions < Grape::Entity
          expose :model_versions, using: ::API::Entities::Ml::Mlflow::ModelVersion, documentation: { is_array: true }
        end
      end
    end
  end
end
