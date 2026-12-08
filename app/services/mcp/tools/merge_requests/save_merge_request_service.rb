# frozen_string_literal: true

module Mcp
  module Tools
    module MergeRequests
      class SaveMergeRequestService < Base::AggregatedService
        include Gitlab::Utils::Override
        include Mcp::Tools::Concerns::ResourceFinder
        include Mcp::Tools::Concerns::MergeRequestResolution
        include Mcp::Tools::Concerns::GranularTokenAuthorization

        CREATE_PARAMS = ::API::Helpers::MergeRequestsHelpers.create_merge_request_mcp_params.freeze
        CREATE_REQUIRED_PARAMS = %i[title source_branch target_branch].freeze
        UPDATE_PARAMS = ::API::Helpers::MergeRequestsHelpers.update_merge_request_mcp_params.freeze
        TODO_PARAMS = %i[todo_action].freeze
        TODO_TARGET_TYPE = 'MergeRequest'
        ROUTE_PATH_PARAMS = %i[id merge_request_iid].freeze
        TODO_FAILED_MESSAGE = 'The to-do action failed.'
        PARTIAL_FAILURE_MESSAGE = 'Merge request updated, but the to-do action failed.'
        MERGE_REQUEST_NOT_FOUND_MESSAGE = 'Merge request not found or inaccessible'

        TodoActionError = Class.new(StandardError)
        UPDATE_ONLY_PARAMS = (UPDATE_PARAMS - CREATE_PARAMS - %i[merge_request_iid] + TODO_PARAMS).freeze

        FORWARDED_KEY = { project_id: :id, assignees: :assignee_ids, reviewers: :reviewer_ids }.freeze

        register_version VERSIONS[:v0_1_0], {
          toolset: :merge_requests,
          human_description: 'Create or update a merge request in a GitLab project.',
          description: <<~DESC.strip,
            Create or update a merge request in a GitLab project.

            merge_request_iid alone decides the operation. Omitting it always creates a new
            merge request; provide it to update an existing one.
            - Create: omit merge_request_iid. title, source_branch, and target_branch are required.
            - Update: provide merge_request_iid.

            Use state_event (close or reopen) to change an existing merge request's state.

            To change only to-dos, provide merge_request_iid and todo_action. todos_updated reports how many
            to-dos changed.
          DESC
          annotations: {
            title: 'Create or update merge request',
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: false,
            openWorldHint: true
          },
          input_schema: {
            type: 'object',
            properties: {
              project_id: {
                type: 'string',
                description: 'ID or full path of the project.'
              },
              merge_request_iid: {
                type: 'integer',
                description: 'Internal ID of the merge request. Provide to update an existing ' \
                  'merge request; omit to create a new one.'
              },
              title: {
                type: 'string',
                description: 'Title of the merge request. Required when creating.'
              },
              description: {
                type: 'string',
                description: 'Description of the merge request.'
              },
              source_branch: {
                type: 'string',
                description: 'Source branch. Required when creating.'
              },
              target_branch: {
                type: 'string',
                description: 'Target branch. Required when creating.'
              },
              target_project_id: {
                type: 'integer',
                description: 'Target project ID for cross-project merge requests. Applies when creating.'
              },
              labels: {
                type: 'array',
                items: { type: 'string' },
                description: 'Label names. Replaces all existing labels.'
              },
              add_labels: {
                type: 'array',
                items: { type: 'string' },
                description: 'Label names to add. Applies when updating.'
              },
              remove_labels: {
                type: 'array',
                items: { type: 'string' },
                description: 'Label names to remove. Applies when updating.'
              },
              assignees: {
                type: 'array',
                items: { type: 'string' },
                description: 'Usernames to assign. Alternative to assignee_ids; provide one. ' \
                  'Pass an empty array to remove all assignees.'
              },
              assignee_ids: {
                type: 'array',
                items: { type: 'integer' },
                description: 'User IDs to assign. Alternative to assignees; provide one.'
              },
              reviewers: {
                type: 'array',
                items: { type: 'string' },
                description: 'Usernames to request review from. Alternative to reviewer_ids; provide one. ' \
                  'Pass an empty array to remove all reviewers.'
              },
              reviewer_ids: {
                type: 'array',
                items: { type: 'integer' },
                description: 'User IDs to request review from. Alternative to reviewers; provide one.'
              },
              milestone_id: {
                type: 'integer',
                description: 'Milestone ID to assign. On update, 0 removes the milestone.'
              },
              milestone: {
                type: 'string',
                description: 'Title of a project or ancestor-group milestone to assign. ' \
                  'Mutually exclusive with milestone_id.'
              },
              remove_source_branch: {
                type: 'boolean',
                description: 'Remove the source branch when the merge request is merged.'
              },
              squash: {
                type: 'boolean',
                description: 'Squash commits into a single commit when merging.'
              },
              state_event: {
                type: 'string',
                enum: %w[close reopen],
                description: 'State transition to perform. Applies when updating.'
              },
              discussion_locked: {
                type: 'boolean',
                description: 'Lock the merge request discussion. Applies when updating.'
              },
              allow_collaboration: {
                type: 'boolean',
                description: 'Allow commits from members who can merge to the target branch. Applies when updating.'
              },
              todo_action: {
                type: 'string',
                enum: %w[mark_as_done],
                description: "mark_as_done marks the current user's to-dos as done. Applies when updating."
              }
            },
            required: ['project_id']
          }
        }

        override :tool_name
        def self.tool_name
          'save_merge_request'
        end

        container_arguments project: :project_id,
          record: { target_project_id: ->(id) { ::Project.find_by_id(id) } }
        # The legacy create_merge_request and update_merge_request schemas only used `id` for the project.
        legacy_id_is_project!

        override :tool_aliases
        def self.tool_aliases
          %w[create_merge_request update_merge_request]
        end

        override :governed_containers
        def governed_containers(arguments)
          tool_governed_containers(arguments) do |args|
            project_id = ::Mcp::Tools::Concerns::UrlParser.unescape_and_scrub_uri(args[:project_id].to_s)

            [lookup_project(project_id)]
          end
        end

        protected

        override :perform_default
        def perform_default(arguments = {})
          transformed_args = transform_arguments(arguments)
          operation = transformed_args[:operation]
          params[:arguments] = transformed_args.except(:operation)
          tool = select_tool(transformed_args)

          raise Base::AggregatedService::ToolNotConfiguredError, self.class.tool_name unless tool

          merge_request = resolve_todo_merge_request!(arguments) if arguments.key?(:todo_action)
          todo_only = todo_only?(merge_request, params[:arguments])
          response = todo_only ? record_dispatch(present_merge_request(merge_request), tool) : execute_sub_tool(tool)
          return response if response[:isError]

          todo_ids = perform_todo_action(merge_request, arguments) if merge_request
          response = enhance_response(response, operation, ignored_params(arguments, operation), todo_ids, todo_only:)
          response[:structuredContent][:todos_updated] = todo_ids.size if todo_ids
          response
        rescue TodoActionError
          record_dispatch(Base::Response.error(todo_only ? TODO_FAILED_MESSAGE : PARTIAL_FAILURE_MESSAGE), tool)
        end

        override :transform_arguments
        def transform_arguments(args)
          args = resolve_usernames(normalize_project_id(args))
          operation = detect_operation(args)

          transformed = case operation
                        when :create then args.slice(*CREATE_PARAMS)
                        when :update then args.slice(*UPDATE_PARAMS)
                        end

          transformed.merge(operation: operation)
        end

        override :select_tool
        def select_tool(args)
          name = :"#{args[:operation]}_merge_request"
          tools.find { |tool| tool.name.to_sym == name }
        end

        private

        def execute_sub_tool(tool)
          record_dispatch(tool.execute(request: request, params: params, reject_unknown_arguments: false), tool)
        end

        def enhance_response(response, operation, ignored, todo_ids = nil, todo_only: false)
          action = if todo_only
                     "To-dos updated via #{self.class.tool_name}: #{todo_ids.size}."
                   else
                     "Merge request #{operation}d successfully via #{self.class.tool_name}."
                   end

          action += " To-dos updated: #{todo_ids.size}." if todo_ids && !todo_only
          action += " Ignored params not valid for #{operation}: #{ignored.join(', ')}." if ignored.any?

          enhance_response_with_operation(
            response,
            operation: operation,
            tool_name: :"#{operation}_merge_request",
            action_description: action
          )
        end

        # The REST API removes the milestone when milestone_id is 0.
        override :arguments_where_zero_is_a_value
        def arguments_where_zero_is_a_value
          %w[milestone_id]
        end

        def ignored_params(arguments, operation)
          allowed = operation == :update ? UPDATE_PARAMS : CREATE_PARAMS
          arguments.keys.map(&:to_sym).reject do |key|
            TODO_PARAMS.include?(key) || allowed.include?(FORWARDED_KEY.fetch(key, key))
          end
        end

        def todo_only?(merge_request, rest_arguments)
          merge_request.present? && (rest_arguments.keys.map(&:to_sym) - ROUTE_PATH_PARAMS).empty?
        end

        def perform_todo_action(merge_request, arguments)
          todo_ids = apply_todo_action(merge_request, arguments)
          log_todo_action(merge_request, arguments, todo_ids)
          todo_ids
        end

        # @note Uses the same entity and options as the REST update route in lib/api/merge_requests.rb.
        def present_merge_request(merge_request)
          body = ::API::Entities::MergeRequest
            .represent(merge_request, current_user: merge_request_reader(merge_request), project: merge_request.project)
            .to_json

          Base::Response.success([{ type: 'text', text: body }], Gitlab::Json.safe_parse(body))
        end

        # @note A to-do-only call skips the REST read route, so this checks the token the same way:
        #   read_merge_request on the project, unless its merge requests are public.
        #   Like REST, a token allowed only because they're public reads as an anonymous user.
        def merge_request_reader(merge_request)
          project = merge_request.project
          response = authorize_granular_token!(project, [:read_merge_request],
            not_found_message: MERGE_REQUEST_NOT_FOUND_MESSAGE, allow_public_access: public_merge_requests?(project))
          return current_user unless response.payload[:public_access]
          return if Ability.allowed?(nil, :read_merge_request, merge_request)

          raise ::Mcp::Tools::Concerns::ResourceFinder::ResourceNotFoundError, MERGE_REQUEST_NOT_FOUND_MESSAGE
        end

        # @note Same rule as allow_public_access_for_enabled_project_features on the REST read route.
        def public_merge_requests?(project)
          return false unless project.public? || project.internal?

          %i[repository merge_requests].all? do |feature|
            project.project_feature.access_level(feature) >= ProjectFeature::ENABLED
          end
        end

        def log_todo_action(merge_request, arguments, todo_ids)
          ::Gitlab::Mcp::Logger.build.conditional_info(
            current_user,
            message: 'MCP merge request to-do action',
            event_name: 'merge_request_todo_action',
            ai_component: 'mcp_server',
            tool_name: self.class.tool_name,
            merge_request_id: merge_request.id,
            todo_action: arguments[:todo_action],
            todo_ids: todo_ids
          )
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(
            e, merge_request_id: merge_request.id, todo_action: arguments[:todo_action]
          )
        end

        def resolve_todo_merge_request!(arguments)
          raise StandardError, "#{self.class.tool_name}: current_user is not set" unless current_user

          merge_request = resolve_merge_request!(arguments)
          authorize_todo_token!
          merge_request
        end

        # @note Same permissions and boundaries as the REST to-do routes in lib/api/todos.rb.
        def authorize_todo_token!
          authorize_granular_token!(:user, [:update_todo], not_found_message: MERGE_REQUEST_NOT_FOUND_MESSAGE)
        end

        def apply_todo_action(merge_request, arguments)
          mark_todos_done(merge_request)
        rescue StandardError => e
          # Never surface the exception text; the REST update (if any) has already committed.
          Gitlab::ErrorTracking.track_exception(
            e, merge_request_id: merge_request.id, todo_action: arguments[:todo_action]
          )
          raise TodoActionError
        end

        def mark_todos_done(merge_request)
          todos = TodosFinder.new(
            users: current_user, state: :pending, type: TODO_TARGET_TYPE, target_id: merge_request.id
          ).execute
          return [] if todos.empty?

          TodoService.new.resolve_todos(todos, current_user, resolved_by_action: :api_done)
        end

        def normalize_project_id(args)
          return args unless args.key?(:project_id)

          args.merge(id: args[:project_id]).except(:project_id)
        end

        def resolve_usernames(args)
          args = args.dup
          resolve_people(args, :assignees, :assignee_ids)
          resolve_people(args, :reviewers, :reviewer_ids)
          args
        end

        def resolve_people(args, usernames_key, ids_key)
          return unless args.key?(usernames_key)

          raise ArgumentError, "Provide #{usernames_key} or #{ids_key}, not both." if args.key?(ids_key)

          args[ids_key] = user_ids_for(args.delete(usernames_key))
        end

        def user_ids_for(usernames)
          usernames = Array(usernames).map(&:to_s)
          return [] if usernames.empty?

          found = ::User.by_username(usernames).index_by { |user| user.username.downcase }

          unless usernames.all? { |name| found.key?(name.downcase) }
            raise ArgumentError, 'One or more usernames could not be resolved.'
          end

          usernames.map { |name| found[name.downcase].id }
        end

        def invoked_via_alias?(operation)
          params[:name].to_s == "#{operation}_merge_request"
        end

        def detect_operation(args)
          if args[:merge_request_iid].present?
            if invoked_via_alias?(:create)
              raise ArgumentError,
                'create_merge_request does not accept merge_request_iid. Remove it to create a new ' \
                  'merge request, or use save_merge_request to update an existing one.'
            end

            return :update
          end

          if invoked_via_alias?(:update)
            raise ArgumentError,
              'update_merge_request requires merge_request_iid. Provide it to update an existing ' \
                'merge request, or use save_merge_request to create one.'
          end

          update_only = UPDATE_ONLY_PARAMS.select { |key| args.key?(key) }
          if update_only.any?
            raise ArgumentError,
              "These fields only apply when updating: #{update_only.join(', ')}. " \
                'Provide merge_request_iid to update, or remove them to create a merge request.'
          end

          if CREATE_REQUIRED_PARAMS.any? { |key| args[key].blank? }
            raise ArgumentError,
              'Cannot determine operation. Provide merge_request_iid to update an existing merge request, ' \
                "or #{CREATE_REQUIRED_PARAMS.join(', ')} to create a new one."
          end

          :create
        end
      end
    end
  end
end
