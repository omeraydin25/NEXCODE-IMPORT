# frozen_string_literal: true

module Mutations
  module Security
    module Finding
      class Dismiss < BaseMutation
        graphql_name 'SecurityFindingDismiss'

        include ::Mutations::Security::FindsSecurityFinding

        authorize :dismiss_vulnerability

        authorize_granular_token permissions: :dismiss_vulnerability,
          boundary_argument: :project_path, boundary_type: :project

        field :uuid, GraphQL::Types::String,
          null: true,
          description: 'UUID of dismissed finding.'

        field :security_finding,
          ::Types::PipelineSecurityReportFindingType,
          null: true,
          description: 'Dismissed finding.'

        argument :uuid,
          GraphQL::Types::String,
          required: true,
          description: 'UUID of the finding to be dismissed.'

        argument :comment,
          GraphQL::Types::String,
          required: false,
          validates: { length: { maximum: ::Vulnerabilities::StateTransition::COMMENT_MAX_LENGTH } },
          description: 'Comment why finding should be dismissed (maximum 50,000 characters).'

        argument :dismissal_reason,
          Types::Vulnerabilities::DismissalReasonEnum,
          required: false,
          description: 'Reason why finding should be dismissed.'

        argument :project_path,
          GraphQL::Types::ID,
          required: false,
          description: 'Full path of the project the finding belongs to. ' \
            'Required when authenticating with a fine-grained access token.'

        def resolve(uuid:, comment: nil, dismissal_reason: nil, project_path: nil)
          security_finding = authorized_find!(uuid: uuid, project_path: project_path)
          result = dismiss_finding(security_finding, comment, dismissal_reason)

          {
            uuid: result.success? ? result.payload[:security_finding][:uuid] : nil,
            security_finding: result.success? ? result.payload[:security_finding] : nil,
            errors: Array(result.message)
          }
        end

        private

        # @note Without a vulnerability, recording the feedback needs admin_vulnerability (see FeedbackPolicy).
        def dismiss_finding(security_finding, comment, dismissal_reason)
          ::Security::Findings::DismissService.new(
            user: current_user,
            security_finding: security_finding,
            comment: comment,
            dismissal_reason: dismissal_reason
          ).execute
        rescue Gitlab::Access::AccessDeniedError
          raise_resource_not_available_error!
        end

        def find_object(uuid:, project_path: nil)
          find_security_finding(uuid, project_path)
        end
      end
    end
  end
end
