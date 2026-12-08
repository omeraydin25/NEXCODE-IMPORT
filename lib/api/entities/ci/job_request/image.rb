# frozen_string_literal: true

module API
  module Entities
    module Ci
      module JobRequest
        class Image < Grape::Entity
          expose :name
          expose :entrypoint, documentation: { type: 'String', is_array: true, nullable: true }
          expose :ports, using: Entities::Ci::JobRequest::Port, documentation: { is_array: true }

          expose :executor_opts
          expose :pull_policy, documentation: { type: 'String', is_array: true, nullable: true }
        end
      end
    end
  end
end
