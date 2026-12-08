# frozen_string_literal: true

module EE
  module Gitlab
    module Ci
      module Config
        module External
          module File
            module Project
              extend ::Gitlab::Utils::Override
              include ::Gitlab::Loggable

              private

              override :project_access_allowed?
              def project_access_allowed?(user, project)
                allowed = super ||
                  security_policy_management_project_access_allowed?(project) ||
                  pipeline_execution_policy_file_access_allowed?(project)

                log_policy_include_access_denied(project) unless allowed

                allowed
              end

              def security_policy_management_project_access_allowed?(project)
                context.logger.instrument(:config_file_project_validate_access_policy) do
                  next false unless policy_management_project_access_allowed?
                  next false unless requesting_project
                  next false unless requesting_project.affected_by_security_policy_management_project?(project)

                  spp_allows_pipeline_access?(project)
                end
              end

              def spp_allows_pipeline_access?(project)
                ::Gitlab::SafeRequestStore.fetch(
                  ['Ci::Config::External::File::Project', 'spp_allows_pipeline_access', project.id]
                ) do
                  ::Security::OrchestrationPolicyConfiguration.policy_management_project?(project) &&
                    project.project_setting.spp_repository_pipeline_access
                end
              end

              def pipeline_execution_policy_file_access_allowed?(project)
                context.logger.instrument(:config_file_project_validate_policy_access) do
                  !!pipeline_execution_context&.ci_config_access_allowed?(
                    config_project: project, file_path: params[:file]
                  )
                end
              end

              # The UI error stays generic so it does not reveal another project's settings; the reasons
              # go to the logs so Support can tell which access path was missing.
              def log_policy_include_access_denied(project)
                return unless policy_management_project_access_allowed? && requesting_project

                ::Gitlab::AppJsonLogger.info(
                  build_structured_payload_labkit(
                    message: 'Pipeline execution policy include access denied',
                    ::Labkit::Fields::GL_PROJECT_ID => requesting_project.id,
                    ::Labkit::Fields::GL_USER_ID => context.user&.id,
                    included_project_id: project.id,
                    policy_project_access_denial_reason: policy_project_access_denial_reason(project),
                    ci_config_access_denial_reason: project.project_setting
                      .pipeline_execution_policy_ci_config_access_denial_reason(
                        file_path: params[:file], requesting_project: requesting_project
                      )
                  )
                )
              rescue StandardError => e
                # Runs inside pipeline creation: logging must never break it.
                ::Gitlab::ErrorTracking.track_exception(e, project_id: project.id)
              end

              def policy_project_access_denial_reason(project)
                unless ::Security::OrchestrationPolicyConfiguration.policy_management_project?(project)
                  return :not_a_security_policy_project
                end

                return :not_linked unless requesting_project.affected_by_security_policy_management_project?(project)

                :disabled
              end

              def policy_management_project_access_allowed?
                pipeline_execution_context&.policy_management_project_access_allowed?
              end

              def pipeline_execution_context
                context.pipeline_policy_context&.pipeline_execution_context
              end

              # Nested includes mutate `context.project` to the immediately enclosing file's project, so we
              # read the pipeline's own project from the stable policy context instead.
              def requesting_project
                pipeline_execution_context.target_project
              end
            end
          end
        end
      end
    end
  end
end
