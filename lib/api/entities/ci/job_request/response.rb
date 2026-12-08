# frozen_string_literal: true

module API
  module Entities
    module Ci
      module JobRequest
        class Response < Grape::Entity
          expose :id, documentation: { type: 'Integer', format: 'int64' }
          expose :token
          expose :job_scoped_runner_token, if: ->(job) { job.job_scoped_runner_token.present? },
            documentation: {
              type: 'String',
              desc: 'Token the runner sends in the `Job-Scoped-Runner-Token` header to update the job and its ' \
                'trace. Absent unless the runner supports `job_scoped_runner_token` and the ' \
                '`ci_job_scoped_runner_token` feature flag is enabled for the runner.'
            }
          expose :allow_git_fetch, documentation: { type: 'Boolean' }

          expose :job_info, using: Entities::Ci::JobRequest::JobInfo do |model|
            model
          end

          expose :git_info, using: Entities::Ci::JobRequest::GitInfo do |model|
            model
          end

          expose :runner_info, using: Entities::Ci::JobRequest::RunnerInfo do |model|
            model
          end

          expose :runner_inputs, as: :inputs, documentation: { type: 'Hash', is_array: true }
          expose :runner_variables, as: :variables, documentation: { type: 'Hash', is_array: true }
          expose :steps, using: Entities::Ci::JobRequest::Step, if: ->(job) { job.run_steps.blank? }, documentation: { is_array: true }

          expose :runtime_hooks, as: :hooks, using: Entities::Ci::JobRequest::Hook, documentation: { is_array: true }
          expose :image, using: Entities::Ci::JobRequest::Image
          expose :services, using: Entities::Ci::JobRequest::Service, documentation: { is_array: true }
          expose :artifacts, using: Entities::Ci::JobRequest::Artifacts, documentation: { is_array: true }
          expose :cache, using: Entities::Ci::JobRequest::Cache, documentation: { is_array: true }
          expose :credentials, using: Entities::Ci::JobRequest::Credentials, documentation: { is_array: true }
          expose :features
          expose :dependencies,
            documentation: { type: 'API::Entities::Ci::JobRequest::Dependency', is_array: true } do |job, options|
            Entities::Ci::JobRequest::Dependency.represent(job.all_dependencies, options.merge(running_job: job))
          end

          expose :run, if: ->(job) { job.run_steps.present? } do |job|
            job.run_steps.to_json
          end

          expose :suspend_options, if: ->(build, _) { build.suspend_options.present? }
        end
      end
    end
  end
end

API::Entities::Ci::JobRequest::Response.prepend_mod_with('API::Entities::Ci::JobRequest::Response')
