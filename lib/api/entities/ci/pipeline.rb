# frozen_string_literal: true

module API
  module Entities
    module Ci
      class Pipeline < PipelineBasic
        expose :before_sha, documentation: { type: 'String', example: 'a91957a858320c0e17f3a0eca7cfacbff50ea29a',
                                             desc: 'SHA of the commit before the pipeline.' }
        expose :tag,
          documentation: { type: 'Boolean', example: false, desc: 'If `true`, the pipeline runs on a Git tag.' }
        expose :yaml_errors, documentation: { type: 'String', example: "widgets:build: needs 'widgets:test'",
                                              desc: 'YAML configuration errors of the pipeline.' }

        expose :user, with: Entities::UserBasic, documentation: { desc: 'User who triggered the pipeline.' }
        expose :created_at, documentation: { type: 'DateTime', example: '2015-12-24T15:51:21.880Z',
                                             desc: 'Timestamp when the pipeline was created.' }
        expose :updated_at, documentation: { type: 'DateTime', example: '2015-12-24T17:54:31.198Z',
                                             desc: 'Timestamp when the pipeline was last updated.' }
        expose :started_at, documentation: { type: 'DateTime', example: '2015-12-24T17:54:30.733Z',
                                             desc: 'Timestamp when the pipeline started running.' }
        expose :finished_at, documentation: { type: 'DateTime', example: '2015-12-24T17:54:31.198Z',
                                              desc: 'Timestamp when the pipeline finished.' }
        expose :committed_at, documentation: { type: 'DateTime', example: '2015-12-24T15:51:21.880Z',
                                               desc: 'Timestamp when the commit was made.' }
        expose :duration,
          documentation: { type: 'Integer', desc: 'Time spent running in seconds', example: 127 }
        expose :queued_duration,
          documentation: { type: 'Integer', desc: 'Time spent enqueued in seconds', example: 63 }
        expose :coverage,
          documentation: {
            type: 'number', format: 'float', example: 98.29, desc: 'Test coverage percentage.'
          } do |pipeline|
          pipeline.present.coverage
        end
        expose :detailed_status, using: DetailedStatusEntity,
          documentation: { desc: 'Detailed status of the pipeline.' } do |pipeline, options|
          pipeline.detailed_status(options[:current_user])
        end
        expose :archived?, as: :archived, documentation: { type: 'Boolean', example: false }
      end
    end
  end
end
