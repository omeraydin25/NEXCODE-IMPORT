# frozen_string_literal: true

module API
  module Ci
    module Helpers
      module PipelinesHelpers
        extend ActiveSupport::Concern
        extend Grape::API::Helpers

        TEST_REPORT_CACHE_EXPIRY = 2.minutes
        TEST_REPORT_SETTLED_CACHE_EXPIRY = 1.hour

        params :optional_scope do
          optional :scope, types: [String, Array[String]],
            desc: 'Scope of jobs to show. Accepts a single job status or an array of job statuses. If omitted, ' \
              'returns all jobs.',
            values: ::CommitStatus::AVAILABLE_STATUSES,
            coerce_with: ->(scope) {
                           case scope
                           when String
                             [scope]
                           when ::Array
                             scope
                           else
                             ['unknown']
                           end
                         },
            documentation: { example: %w[pending running] }
        end

        params :create_pipeline_params do
          requires :ref, type: String,
            desc: 'Branch or tag to run the pipeline on. For merge request pipelines, use the merge request ' \
              'pipelines endpoint.',
            documentation: { example: 'develop' }
          optional :variables, type: Array, object_elements: true,
            desc: 'Array of variables to make available in the pipeline. Each variable is a hash with `key`, ' \
              '`value`, and `variable_type`. If `variable_type` is omitted, it defaults to `env_var`.' do
            optional :key, type: String, desc: 'Key of the variable.', documentation: { example: 'UPLOAD_TO_S3' }
            optional :value, type: String, desc: 'Value of the variable.', documentation: { example: 'true' }
            optional :variable_type, type: String,
              values: ::Ci::PipelineVariable.variable_types.keys, default: 'env_var',
              desc: 'Type of the variable.'
          end
          optional :inputs, type: Hash, desc: 'Map of inputs, as key-value pairs, to use when creating the pipeline. ' \
                                          '[Introduced](https://gitlab.com/gitlab-org/gitlab/-/issues/519958) in ' \
                                          'GitLab 17.10. [Generally ' \
                                          'available](https://gitlab.com/gitlab-org/gitlab/-/issues/536548) in ' \
                                          'GitLab 18.1. Feature flag `ci_inputs_for_pipelines` removed.'
        end

        def test_report_cache_key_and_expiry
          version = test_report_settled_version
          return [[user_project, pipeline, current_user&.id], TEST_REPORT_CACHE_EXPIRY] unless version

          # Not keyed on the project record: its updated_at moves with project activity.
          # full_path is in the key because the report holds project URLs.
          key = [:pipeline_test_report, user_project.full_path, pipeline.id, current_user.id, version]

          [key, TEST_REPORT_SETTLED_CACHE_EXPIRY]
        end

        def test_report_settled_version
          # Anonymous callers share one entry. An agent acting for the user has the user's ID
          # but narrower access, so it must not get an entry rendered for the user.
          return if current_user.nil? || current_user.composite_identity_enforced?
          return unless pipeline.complete? && pipeline.has_test_reports?
          return unless Feature.enabled?(:extend_cache_for_settled_pipeline_test_reports, user_project)

          # A job that runs again moves a pipeline in the hierarchy out of a completed status.
          pipelines = pipeline.self_and_project_descendants.select(:status, :updated_at).to_a
          return unless pipelines.all?(&:complete?)

          pipelines.filter_map(&:updated_at).max&.utc&.to_fs(:usec)
        end
      end
    end
  end
end

API::Ci::Helpers::PipelinesHelpers.prepend_mod
