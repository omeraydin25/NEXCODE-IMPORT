# frozen_string_literal: true

module API
  module Entities
    module Ai
      module DuoWorkflows
        class SessionCapsule < Grape::Entity
          include ::API::Helpers::RelatedResourcesHelpers

          expose :id, documentation: { type: 'Integer', example: 1 }
          expose :workflow_id, documentation: { type: 'Integer', example: 1 }
          expose :thread_ts, documentation: { type: 'String', example: '1f0a3b2c-4d5e-6f70-8192-a3b4c5d6e7f8' }
          expose :size, documentation: { type: 'Integer', example: 4096 }
          expose :created_at, documentation: { type: 'DateTime', example: '2026-10-14T10:43:27.633Z' }
          expose :expire_at, documentation: { type: 'DateTime', example: '2026-11-13T10:43:27.624Z' }
          expose :download_url, documentation: {
            type: 'String',
            example: 'https://gitlab.example.com/api/v4/ai/duo_workflows/workflows/1/capsules/1/download'
          } do |capsule|
            expose_url(api_v4_ai_duo_workflows_workflows_capsules_download_path(
              workflow_id: capsule.workflow_id, capsule_id: capsule.id
            ))
          end
        end
      end
    end
  end
end
