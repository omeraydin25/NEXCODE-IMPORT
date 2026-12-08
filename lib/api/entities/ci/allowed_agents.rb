# frozen_string_literal: true

module API
  module Entities
    module Ci
      class AllowedAgents < Grape::Entity
        expose :allowed_agents,
          using: ::API::Entities::Clusters::Agents::Authorizations::CiAccess,
          documentation: { is_array: true }

        expose :job, documentation: { type: 'Hash' } do
          expose :id, documentation: { type: 'Integer', format: 'int64', example: 1 }
        end

        expose :pipeline, documentation: { type: 'Hash' } do
          expose :id, documentation: { type: 'Integer', format: 'int64', example: 1 }
        end

        expose :project, documentation: { type: 'Hash' } do
          expose :id, documentation: { type: 'Integer', format: 'int64', example: 1 }
          expose :groups, documentation: { type: 'Hash', is_array: true } do
            expose :id, documentation: { type: 'Integer', format: 'int64', example: 1 }
          end
        end

        expose :user, documentation: { type: 'Hash' } do
          expose :id, documentation: { type: 'Integer', format: 'int64', example: 1 }
          expose :username, documentation: { type: 'String', example: 'root' }
          expose :roles_in_project, documentation: { type: 'String', is_array: true, example: %w[guest developer] }
        end

        expose :environment, documentation: { type: 'Hash' } do
          expose :tier, documentation: { type: 'String', example: 'production' }
          expose :slug, documentation: { type: 'String', example: 'production' }
        end
      end
    end
  end
end
