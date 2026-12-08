# frozen_string_literal: true

module API
  module Entities
    module Ci
      module JobRequest
        class JobInfo < Grape::Entity
          expose :id, documentation: { type: 'Integer', format: 'int64' }
          expose :name, :stage
          expose :tag_list, documentation: { type: 'String', is_array: true, example: %w[docker ruby] } do |build|
            build.tag_list.sort
          end

          expose :pipeline_id, documentation: { type: 'Integer', format: 'int64' }

          expose :project_id, documentation: { type: 'Integer', format: 'int64' }
          expose :project_name do |build|
            build.project.name
          end
          expose :project_full_path do |build|
            build.project.full_path
          end

          expose :namespace_id, documentation: { type: 'Integer', format: 'int64' } do |build|
            build.project.namespace_id
          end

          expose :root_namespace_id, documentation: { type: 'Integer', format: 'int64' } do |build|
            build.project.root_namespace.id
          end

          expose :organization_id, documentation: { type: 'Integer', format: 'int64' } do |build|
            build.project.organization_id
          end

          expose :instance_id, :instance_uuid
          expose :user_id, :scoped_user_id, documentation: { type: 'Integer', format: 'int64', nullable: true }

          expose :time_in_queue_seconds, documentation: { type: 'Integer', nullable: true }
          expose :project_jobs_running_on_instance_runners_count
          expose :queue_size, :queue_depth, documentation: { type: 'Integer' }
        end
      end
    end
  end
end
