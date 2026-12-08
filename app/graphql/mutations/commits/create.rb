# frozen_string_literal: true

module Mutations
  module Commits
    class Create < BaseMutation
      graphql_name 'CommitCreate'

      include FindsProject
      include Gitlab::InternalEventsTracking

      class UrlHelpers
        include GitlabRoutingHelper
        include Gitlab::Routing
      end

      argument :project_path, GraphQL::Types::ID,
        required: true,
        description: 'Project full path the branch is associated with.'

      argument :branch, GraphQL::Types::String,
        required: true,
        description: 'Name of the branch to commit into, it can be a new branch.'

      argument :start_branch, GraphQL::Types::String,
        required: false,
        description: 'If on a new branch, name of the original branch.'

      argument :start_sha, GraphQL::Types::String,
        required: false,
        description: 'SHA of the commit to start the new branch from. Mutually exclusive with startBranch.'

      argument :start_project_path, GraphQL::Types::ID,
        required: false,
        description: 'Full path of the project to start the commit from. ' \
          'Must be the project itself or a project it was forked from.'

      argument :message,
        GraphQL::Types::String,
        required: true,
        description: copy_field_description(Types::Repositories::CommitType, :message)

      argument :actions,
        [Types::CommitActionType],
        required: false,
        default_value: [],
        replace_null_with_default: true,
        description: 'Array of action hashes to commit as a batch.'

      argument :allow_empty,
        GraphQL::Types::Boolean,
        required: false,
        default_value: false,
        replace_null_with_default: true,
        description: 'Indicates whether an empty commit can be created. Defaults to `false`.'

      field :commit_pipeline_path,
        GraphQL::Types::String,
        null: true,
        description: "ETag path for the commit's pipeline."

      field :commit,
        Types::Repositories::CommitType,
        null: true,
        description: 'Commit after mutation.'

      field :content,
        [GraphQL::Types::String],
        null: true,
        deprecated: { reason: 'Not returned when any action uses `contentFile`', milestone: '19.7' },
        description: 'Contents of the commit.'

      validates mutually_exclusive: [:start_branch, :start_sha]

      authorize :push_code
      authorize_granular_token permissions: :push_code, boundary_argument: :project_path,
        boundary_type: :project

      def resolve(project_path:, branch:, message:, **args)
        actions = args[:actions]
        allow_empty = args[:allow_empty]

        project = authorized_find!(project_path)

        if actions.blank? && !allow_empty
          raise Gitlab::Graphql::Errors::ArgumentError,
            'Provide at least one action, or set allowEmpty to true.'
        end

        action_hashes = actions.map(&:to_h)

        check_content_file_size_limits!(action_hashes)

        start_project = fetch_start_project(args[:start_project_path])
        echoed_content = echoable_content(action_hashes)

        assign_content_files!(action_hashes)

        attributes = {
          commit_message: message,
          branch_name: branch,
          start_branch: args[:start_sha] ? nil : (args[:start_branch] || branch),
          start_sha: args[:start_sha],
          start_project: start_project,
          actions: action_hashes
        }.compact

        result = ::Files::MultiService.new(project, current_user, attributes).execute

        track_ci_config_creation(project, actions) if result[:status] == :success

        {
          content: echoed_content,
          commit: (project.repository.commit(result[:result]) if result[:status] == :success),
          commit_pipeline_path: UrlHelpers.new.graphql_etag_pipeline_sha_path(result[:result]),
          errors: Array.wrap(result[:message])
        }
      end

      private

      # Mirrors the REST endpoint's lookup: a start project the user cannot see reads as missing.
      # Whether it may seed the commit is decided in Commits::CreateService.
      def fetch_start_project(full_path)
        return unless full_path

        start_project = find_object(full_path)
        return start_project if start_project && Ability.allowed?(current_user, :read_project, start_project)

        raise_resource_not_available_error!('startProjectPath does not exist or you cannot read it.')
      end

      # @param action_hashes [Array<Hash>]
      # @return [void]
      def check_content_file_size_limits!(action_hashes)
        total_size = action_hashes.sum { |action| action[:content_file]&.size.to_i }

        message = Gitlab::Utils::Bytesize.too_long_message(
          total_size, ::Repositories::CommitsUploader.max_request_size
        )

        raise Gitlab::Graphql::Errors::ArgumentError, "total contentFile size #{message}" if message

        return if total_size <= ::Repositories::CommitsUploader::MAX_RATE_LIMITED_REQUEST_SIZE

        return unless ::Gitlab::ApplicationRateLimiter.throttled_request?(
          context[:request], current_user, :user_large_commit_request, scope: { user: current_user }
        )

        raise_resource_not_available_error! ::Gitlab::ApplicationRateLimiter.throttled_error_message
      end

      # @note The field's items are non-null, so a batch with any action lacking `content` is not
      #   echoed. That covers uploads, which are streamed to Gitaly without being read.
      # @param action_hashes [Array<Hash>]
      # @return [Array<String>, nil]
      def echoable_content(action_hashes)
        contents = action_hashes.pluck(:content) # rubocop:disable CodeReuse/ActiveRecord -- Array#pluck

        contents unless contents.include?(nil)
      end

      # @note One upload can be mapped to several actions and each consumer reads to
      #   EOF, so every read starts from the beginning of the shared descriptor.
      class RewoundUpload
        def initialize(upload)
          @upload = upload
        end

        def to_io
          @upload.rewind
          @upload.to_io
        end

        def read
          @upload.rewind
          @upload.read
        end
      end

      # @param action_hashes [Array<Hash>]
      # @return [void]
      def assign_content_files!(action_hashes)
        action_hashes.each do |action|
          content_file = action.delete(:content_file)
          next unless content_file

          action[:content] = RewoundUpload.new(content_file)
        end

        nil
      end

      def track_ci_config_creation(project, actions)
        creates_ci_config = actions.any? do |action|
          action[:action].to_s == 'create' && action[:file_path] == project.ci_config_path_or_default
        end

        return unless creates_ci_config

        track_internal_event(
          'create_ci_config_file_from_pipeline_editor',
          user: current_user,
          project: project,
          namespace: project.namespace
        )
      end
    end
  end
end
