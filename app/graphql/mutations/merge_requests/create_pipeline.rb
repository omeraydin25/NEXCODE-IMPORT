# frozen_string_literal: true

module Mutations
  module MergeRequests
    class CreatePipeline < BaseMutation
      graphql_name 'MergeRequestPipelineCreate'

      description 'Creates a pipeline for a merge request in the background. ' \
        'Check the result in `MergeRequest.pipelineCreationRequests`.'

      include Mutations::ResolvesIssuable

      # Same as `pipelineCreate`, so a user-triggered run ignores `[skip ci]`.
      EXECUTE_OPTIONS = { ignore_skip_ci: true }.freeze

      argument :project_path, GraphQL::Types::ID,
        required: true,
        description: 'Full path of the project.'

      argument :iid, GraphQL::Types::String,
        required: true,
        description: 'IID of the merge request to create the pipeline for.'

      argument :variables, [Types::Ci::VariableInputType],
        required: false,
        validates: { length: { maximum: Types::BaseArgument::MAX_ARRAY_SIZE } },
        description: "CI/CD variables for the pipeline. Maximum of #{Types::BaseArgument::MAX_ARRAY_SIZE} variables."

      argument :inputs, [Types::Ci::Inputs::InputType],
        required: false,
        validates: { length: { maximum: Types::BaseArgument::MAX_ARRAY_SIZE } },
        description: "CI/CD inputs for the pipeline. Maximum of #{Types::BaseArgument::MAX_ARRAY_SIZE} inputs."

      # Matches the REST endpoint. Ci::CreatePipelineService checks :create_pipeline on the pipeline project.
      authorize :read_merge_request
      authorize_granular_token permissions: :create_merge_request_pipeline, boundary_argument: :project_path,
        boundary_type: :project

      def resolve(project_path:, iid:, variables: [], inputs: [])
        merge_request = authorized_find!(project_path: project_path, iid: iid)

        params = EXECUTE_OPTIONS.merge(
          allow_duplicate: true,
          variables_attributes: variables.map(&:to_h),
          inputs: inputs.to_h { |input| [input.name, input.value] }
        )

        service = ::MergeRequests::CreatePipelineService.new(
          project: merge_request.project, current_user: current_user, params: params
        )

        error = async_error(service, merge_request)
        return { errors: [error] } if error

        service.execute_async(merge_request, user_initiated: true)

        { errors: [] }
      end

      private

      # @note The worker checks too, but only after the request and job exist.
      def async_error(service, merge_request)
        return if service.allowed?(merge_request)
        return 'Cannot create a pipeline for this merge request: no commits to build.' if merge_request.has_no_commits?

        'Insufficient permissions to create a new pipeline'
      end

      def find_object(project_path:, iid:)
        resolve_issuable(type: :merge_request, parent_path: project_path, iid: iid)
      end
    end
  end
end
