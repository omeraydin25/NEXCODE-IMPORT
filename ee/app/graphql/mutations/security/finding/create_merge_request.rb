# frozen_string_literal: true

module Mutations
  module Security
    module Finding
      class CreateMergeRequest < BaseMutation
        graphql_name 'SecurityFindingCreateMergeRequest'

        include ::Mutations::Security::FindsSecurityFinding

        authorize :admin_vulnerability

        authorize_granular_token permissions: :create_vulnerability_merge_request_link,
          boundary_argument: :project_path, boundary_type: :project

        field :merge_request,
          Types::MergeRequestType,
          null: true,
          description: 'Merge Request created after mutation.'

        argument :uuid,
          GraphQL::Types::String,
          required: true,
          description: 'UUID of the security finding to be used to create a merge request.'

        argument :project_path,
          GraphQL::Types::ID,
          required: false,
          description: 'Full path of the project the finding belongs to. ' \
            'Required when authenticating with a fine-grained access token.'

        def resolve(uuid:, project_path: nil)
          finding = authorized_find!(uuid: uuid, project_path: project_path)

          prepare_response_for(::Vulnerabilities::SecurityFinding::CreateMergeRequestService.new(
            project: finding.project,
            current_user: current_user,
            params: { security_finding: finding }
          ).execute)
        end

        private

        def find_object(uuid:, project_path: nil)
          find_security_finding(uuid, project_path).tap do |finding|
            raise_resource_not_available_error! if finding.blank?

            authorize!(finding.project)
          end
        end

        def prepare_response_for(result)
          return { errors: result.errors } if result.error?

          {
            errors: [],
            merge_request: result.payload[:merge_request]
          }
        end
      end
    end
  end
end
