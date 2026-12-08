# frozen_string_literal: true

module API
  module Entities
    module Ci
      module JobRequest
        class Dependency < Grape::Entity
          expose :id, documentation: { type: 'Integer', format: 'int64', example: 1, desc: 'ID of the job.' }
          expose :name, documentation: { type: 'String', example: 'build', desc: 'Name of the job.' }

          expose :token,
            documentation: {
              type: 'String', example: 'glcbt-64_abc', desc: 'Token of the running job, to download the artifacts.'
            } do |_job, options|
            options[:running_job]&.token
          end

          expose :artifacts_file, using: Entities::Ci::JobArtifactFile, if: ->(job, _) { job.available_artifacts? }
        end
      end
    end
  end
end
