# frozen_string_literal: true

module Mutations
  module Security
    module Finding
      class RevertToDetected < BaseMutation
        graphql_name 'SecurityFindingRevertToDetected'

        include ::Mutations::Security::FindsSecurityFinding

        authorize :revert_vulnerability

        authorize_granular_token permissions: :revert_vulnerability,
          boundary_argument: :project_path, boundary_type: :project

        field :security_finding,
          ::Types::PipelineSecurityReportFindingType,
          null: true,
          description: 'Finding reverted to detected.'

        argument :uuid,
          GraphQL::Types::String,
          required: true,
          description: 'UUID of the finding to be dismissed.'

        argument :comment,
          GraphQL::Types::String,
          required: false,
          validates: { length: { maximum: ::Vulnerabilities::StateTransition::COMMENT_MAX_LENGTH } },
          description: 'Comment that explains why the finding was reverted to detected ' \
            'status (maximum 50,000 characters).'

        argument :project_path,
          GraphQL::Types::ID,
          required: false,
          description: 'Full path of the project the finding belongs to. ' \
            'Required when authenticating with a fine-grained access token.'

        def resolve(uuid:, comment: nil, project_path: nil)
          security_finding = authorized_find!(uuid: uuid, project_path: project_path)
          project = security_finding.project
          vulnerability = security_finding.vulnerability
          dismissal_feedback = security_finding.dismissal_feedback

          result =
            if vulnerability
              ::Vulnerabilities::RevertToDetectedService.new(current_user, vulnerability, comment).execute
            elsif dismissal_feedback # eslif to be removed with https://gitlab.com/gitlab-org/gitlab/-/issues/324899
              revert_dismissal_feedback(project, dismissal_feedback)
            end

          {
            security_finding: security_finding.reset,
            errors: result&.errors || []
          }
        end

        private

        # @note Without a vulnerability, removing the feedback needs admin_vulnerability (see FeedbackPolicy).
        def revert_dismissal_feedback(project, dismissal_feedback)
          VulnerabilityFeedback::DestroyService
            .new(project, current_user, dismissal_feedback, revert_vulnerability_state: false)
            .execute
        rescue Gitlab::Access::AccessDeniedError
          raise_resource_not_available_error!
        end

        def find_object(uuid:, project_path: nil)
          # The with_feedbacks and with_pipeline_entities can be removed with
          # https://gitlab.com/gitlab-org/gitlab/-/issues/324899
          scope = ::Security::Finding
            .with_vulnerability
            .with_feedbacks
            .with_pipeline_entities

          find_security_finding(uuid, project_path, scope: scope)
        end
      end
    end
  end
end
