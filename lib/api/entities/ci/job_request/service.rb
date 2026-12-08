# frozen_string_literal: true

module API
  module Entities
    module Ci
      module JobRequest
        class Service < Grape::Entity
          expose :name
          expose :entrypoint, documentation: { type: 'String', is_array: true, nullable: true }
          expose :ports, using: Entities::Ci::JobRequest::Port, documentation: { is_array: true }

          expose :executor_opts
          expose :pull_policy, documentation: { type: 'String', is_array: true, nullable: true }
          expose :alias
          expose :command, documentation: { type: 'String', is_array: true, nullable: true }
          expose :variables, documentation: { type: 'Hash', is_array: true, nullable: true }
        end
      end
    end
  end
end
