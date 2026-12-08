# frozen_string_literal: true

module API
  module Orbit
    class Data < ::API::Base
      include ::API::Concerns::AiWorkflowsAccess
      include ::API::Helpers::HeadersHelpers
      include APIGuard

      helpers ::API::Orbit::QueryResponseHelpers

      feature_category :knowledge_graph
      urgency :low

      GRPC_CODE_TO_HTTP_STATUS = {
        ::GRPC::Core::StatusCodes::DEADLINE_EXCEEDED => 504,
        ::GRPC::Core::StatusCodes::PERMISSION_DENIED => 404,
        ::GRPC::Core::StatusCodes::INVALID_ARGUMENT => 400,
        ::GRPC::Core::StatusCodes::NOT_FOUND => 404,
        ::GRPC::Core::StatusCodes::UNAVAILABLE => 503
      }.freeze
      GRPC_DEFAULT_HTTP_STATUS = 500
      GRPC_CODE_HEADER = 'X-GKG-Grpc-Code'
      GRPC_ERROR_MESSAGE = ::Analytics::KnowledgeGraph::GrpcClient::ConnectionError::GENERIC_MESSAGE
      SKILL_CACHE_CONTROL = 'private, max-age=0, must-revalidate'

      # Although this API endpoint responds to POST requests, it is a read-only operation
      allow_access_with_scope :read_api
      allow_ai_workflows_access

      before do
        authenticate!

        unless route.settings[:skip_orbit_entitlement]
          not_found! unless ::Analytics::KnowledgeGraph.enabled_for?(current_user)

          forbidden! unless ::Analytics::KnowledgeGraph::OrbitLicense.available_for?(current_user)
        end
      end

      helpers do
        def source_type(frontend_subtype: nil)
          oauth_access_token = access_token if access_token.is_a?(::OauthAccessToken) ||
            access_token.is_a?(::Authn::Tokens::StatelessAccessToken)

          ::Analytics::KnowledgeGraph::SourceType.for_orbit_request(
            request: request,
            oauth_access_token: oauth_access_token,
            frontend_subtype: frontend_subtype
          )
        end

        def orbit_response_format
          params[:response_format].to_sym
        end

        def grpc_client
          @grpc_client ||= ::Analytics::KnowledgeGraph::GrpcClient.new
        end

        include ::Analytics::Orbit::TargetResolver

        def require_enabled_namespaces!
          context = ::Analytics::KnowledgeGraph::AuthorizationContext.for(current_user)
          forbidden!('No Orbit enabled namespaces available') unless context.has_enabled_namespaces?
        end

        def orbit_enabled_root?(target)
          ::Analytics::KnowledgeGraph::AuthorizationContext.for(current_user)
            .enabled_root_namespace?(target.root_ancestor.id)
        end

        def orbit_request_context(resolved_source_type = source_type)
          ::Analytics::KnowledgeGraph::RequestContext.from_request(
            request, source_type: resolved_source_type, access_token: access_token
          )
        end

        def present_orbit_context(context, format)
          return present context, with: ::API::Entities::Orbit::Context unless format == :llm

          env['api.format'] = :txt
          content_type 'text/plain; charset=utf-8'
          body ::Analytics::Orbit::ContextLlmFormatter.new(context).execute
        end

        def require_skills_available!
          skills_available = ::Analytics::KnowledgeGraph.service_configured? &&
            ::Analytics::KnowledgeGraph::AuthorizationContext.for(current_user).has_enabled_namespaces?

          render_api_error!('Skills are not available', 404) unless skills_available
        end

        def fetch_skill(metadata_only: false)
          grpc_client.get_skill(
            name: params[:name],
            metadata_only: metadata_only,
            user: current_user,
            request_context: orbit_request_context
          )
        rescue ::Analytics::KnowledgeGraph::GrpcClient::ConnectionError => e
          render_api_error!('Skills are not available', 404) if e.grpc_code == ::GRPC::Core::StatusCodes::UNIMPLEMENTED
          raise unless e.grpc_code == ::GRPC::Core::StatusCodes::NOT_FOUND

          render_api_error!(e.grpc_details.presence || 'Skill not found', 404)
        end

        def skill_collection_etag(skills)
          pairs = skills.map { |skill| [skill['name'], skill['version']] }.sort
          %("#{Digest::SHA256.hexdigest(Gitlab::Json.generate(pairs))}")
        end

        def skill_etag(skill)
          %("#{skill['version']}")
        end

        def set_skill_cache_headers!(skill)
          header 'ETag', skill_etag(skill)
          header 'Cache-Control', SKILL_CACHE_CONTROL
        end

        def skill_etag_matches?(etag)
          validators = headers['If-None-Match'].to_s.split(',').map(&:strip)
          validators.include?('*') || validators.any? { |candidate| candidate.delete_prefix('W/') == etag }
        end

        def present_orbit_grep(grep)
          return present grep, with: ::API::Entities::Orbit::Grep unless orbit_response_format == :llm

          env['api.format'] = :txt
          content_type 'text/plain; charset=utf-8'
          body ::Analytics::Orbit::GrepLlmFormatter.new(grep).execute
        end
      end

      rescue_from ::Analytics::KnowledgeGraph::GrpcClient::AuthorizationError do
        error!('503 Service Unavailable', 503)
      end

      rescue_from ::Analytics::KnowledgeGraph::GoverningNamespaceGuard::RequiredError do |e|
        error!(e.contract.as_json, 422)
      end

      rescue_from ::Analytics::KnowledgeGraph::GrpcClient::ConnectionError do |e|
        status = GRPC_CODE_TO_HTTP_STATUS.fetch(e.grpc_code, GRPC_DEFAULT_HTTP_STATUS)
        error!({ code: e.grpc_code, message: GRPC_ERROR_MESSAGE }, status, { GRPC_CODE_HEADER => e.grpc_code.to_s })
      end

      namespace :orbit do
        desc 'List all graph entities that match a search' do
          detail 'Searches for readable entities in an Orbit namespace or project. The user needs at least the ' \
            'Reporter role in a group under the top-level group of the target, and Orbit must be turned on for ' \
            'that top-level group. Where the instance license covers Orbit, administrators in Admin Mode and ' \
            'auditors only need Orbit turned on for the top-level group of the target. On GitLab.com, they still ' \
            'need the usual Orbit entitlement: a Reporter membership in an entitled top-level group. With a ' \
            'fine-grained personal access token, the token needs the `read_orbit` and `use_global_search` ' \
            'permissions. Returns `400 Bad Request` when GitLab search treats the search as abusive, for ' \
            'example a stop word or a term that is too short or too long, when `per_scope` is greater than ' \
            '`limit`, or when `scopes` is empty or contains an unknown scope. Requests count toward the Orbit ' \
            'query rate limit. They also count once toward the search rate limit, plus once for each further ' \
            'scope searched. After that limit is reached during the search, the remaining scopes return ' \
            '`rate_limited` without searching. Exactly one of `full_path`, `namespace_id`, or `project_id` ' \
            'is required. Scopes are searched in a fixed order: work items, merge requests, blobs, commits, ' \
            'notes, milestones, users, projects, groups, and branches. The total `limit` applies only to the ' \
            'selected scopes. `branches` matches branch names in a project. It needs permission to read the ' \
            'code, and `read_branch` for a fine-grained token. Otherwise, it returns ' \
            '`not_available_for_target`. Files use a `reference` with `project_id`, `project_path`, `path`, ' \
            '`branch`, and `commit_sha`. `branch` is the default branch for Advanced Search and Zoekt results. ' \
            '`commit_sha` is the indexed commit for Advanced Search results, and `null` otherwise. Commits use ' \
            'a `reference` with `project_id`, `project_path`, and `sha`. Merge requests and work items use a ' \
            '`reference` with the global database `id`, the `iid`, and `project_path`. Group-level work items ' \
            'have `namespace_path` instead of `project_path`. Notes use a `reference` with the global database ' \
            '`id` and a `noteable_reference` to what they belong to, for example ' \
            '`example-group/example-project!42` for a merge request, `example-group/example-project#7` for a ' \
            'work item, or `example-group/example-project@<sha>` for a commit. Notes on merge requests and work ' \
            'items also have the `noteable` token, for example `MergeRequest[42]`. Notes on other noteables, ' \
            'such as snippets and designs, have only the `id`. Branches use a `reference` with `project_id`, ' \
            '`project_path`, and `name`. Other entities use a reference with the global database `id`. With ' \
            '`response_format=llm`, the response is compact `text/plain`: an `orbit_grep` header line with ' \
            '`version`, `target`, `search`, `scopes`, `results`, and `truncated`, then one line per result ' \
            'starting with `- ` and its token or type, and one line per skipped or failed scope starting with ' \
            '`! `, for example `! skipped scope=notes reason=limit_reached`. ' \
            'This feature was introduced in GitLab 19.6.'
          tags %w[orbit]
          hidden true
          success code: 200, model: ::API::Entities::Orbit::Grep
          failure [
            { code: 400, message: 'Bad request' },
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not found' },
            { code: 429, message: 'Too many requests' }
          ]
        end
        params do
          requires :search, type: String, allow_blank: false,
            desc: 'Search terms. Must contain between 2 and 256 bytes after leading and trailing whitespace is removed.'
          optional :namespace_id, type: Integer,
            desc: 'ID of a group. Required if `full_path` and `project_id` are omitted.'
          optional :project_id, type: Integer,
            desc: 'ID of a project. Required if `full_path` and `namespace_id` are omitted.'
          optional :full_path, type: String, limit: 255,
            desc: 'Full path of a project or group. Maximum 255 characters. ' \
              'Required if `namespace_id` and `project_id` are omitted.'
          optional :response_format, type: String, values: %w[raw llm], default: 'raw',
            desc: 'Response format. One of `raw` or `llm`. Default is `raw`.'
          optional :limit, type: Integer, values: 1..50, default: 20,
            desc: 'Maximum total results. From 1 to 50. Default is 20.'
          optional :per_scope, type: Integer, values: 1..10, default: 5,
            desc: 'Maximum results per scope. From 1 to 10 and no greater than `limit`. Default is 5.'
          optional :scopes, type: Array[String],
            coerce_with: ->(value) {
              ::Analytics::Orbit::GrepService.normalize_scopes(
                ::API::Validations::Types::CommaSeparatedToArray.coerce.call(value)
              )
            },
            values: ::Analytics::Orbit::GrepService::SCOPE_DEFINITIONS.keys,
            desc: 'Scopes to search, as a comma-separated list or repeated `scopes[]` parameters. Valid values: ' \
              '`work_items`, `merge_requests`, `blobs`, `commits`, `notes`, `milestones`, `users`, `projects`, ' \
              '`groups`, and `branches`, or a node type, singular, or alias such as `MergeRequest`, `mr`, ' \
              '`issue`, or `comment`. Defaults to all scopes except `branches`.'
          exactly_one_of :namespace_id, :project_id, :full_path
        end
        # Grep runs the same searches as /search, so a token also needs use_global_search.
        route_setting :authorization, permissions: [:read_orbit, :use_global_search], boundary_type: :user
        route_setting :lifecycle, :experiment
        get :grep do
          search = params[:search].strip
          bad_request!('search must contain between 2 and 256 bytes') unless search.bytesize.between?(2, 256)
          bad_request!('per_scope cannot exceed limit') if params[:per_scope] > params[:limit]
          bad_request!('scopes cannot be empty') if params.key?(:scopes) && params[:scopes].blank?

          check_orbit_query_rate_limit!
          check_rate_limit!(
            :search_rate_limit,
            scope: { user: current_user },
            users_allowlist: Gitlab::CurrentSettings.current_application_settings.search_rate_limit_allowlist
          )
          require_enabled_namespaces!

          context = resolve_graph_status_context(params)
          not_found!('Namespace') unless context

          target = context[:target]
          ability = target.is_a?(Project) ? :read_project : :read_group
          not_found!('Namespace') unless can?(current_user, ability, target)
          not_found!('Namespace') unless orbit_enabled_root?(target)

          grep = ::Analytics::Orbit::GrepService.new(
            target,
            current_user: current_user,
            search: search,
            limit: params[:limit],
            per_scope: params[:per_scope],
            scopes: params[:scopes] || ::Analytics::Orbit::GrepService::DEFAULT_SCOPES,
            access_token: access_token
          ).execute
          present_orbit_grep(grep)
        rescue ::Analytics::Orbit::GrepService::AbusiveSearchError => e
          bad_request!(e.message)
        end

        desc 'Execute a query' do
          detail 'Executes a query against the Orbit gRPC service. ' \
            'For `response_format` `llm` and `gql`, the response is `text/plain`.'
          success code: 200, schema: 'orbit/query_response'
          tags %w[orbit]
          failure [
            { code: 400, message: 'Bad request' },
            { code: 401, message: 'Unauthorized' },
            { code: 402, message: 'Payment required' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not found' },
            { code: 422, message: 'Unprocessable entity' },
            { code: 429, message: 'Too many requests' },
            { code: 502, message: 'Bad gateway' },
            { code: 504, message: 'Gateway timeout' }
          ]
        end
        params do
          requires :query, type: String, desc: 'GQL query text'
          optional :response_format, type: String, values: %w[raw llm gql],
            default: 'raw', desc: 'Response format: raw, llm, or gql'
          optional :source_type, type: String,
            desc: 'Subtype of a request from the GitLab UI. Only `code_intelligence` has an effect. ' \
              'The API ignores the attribute for requests that do not come from a GitLab UI session.'
        end
        route_setting :tier, :premium
        route_setting :authorization, permissions: :read_orbit, boundary_type: :user
        post :query do
          check_orbit_query_rate_limit!
          require_enabled_namespaces!

          render_orbit_query!(
            query: declared_params[:query],
            user: current_user,
            format: orbit_response_format,
            request_context: orbit_request_context(source_type(frontend_subtype: params[:source_type]))
          )
        end

        desc 'Execute a named query' do
          detail 'Executes a server-defined named query against the Orbit gRPC service. Orbit defines its ' \
            'named queries on the server, so they stay in step with the query language and the schema. ' \
            'For programmatic use, this endpoint is preferred over `POST /orbit/query`. The GraphQL field ' \
            '`Query.orbit.queryTemplates` lists the named queries. Each query template has a `name`, a ' \
            '`description`, and the GQL `query` it runs. The `name` of a query template is passed as ' \
            '`:name` in the path. Requires a JSON request body: form encoding stringifies nested ' \
            'parameter values, which the per-query parameter schemas reject. This endpoint can return the ' \
            'same errors as `POST /orbit/query`.'
          success code: 200, schema: 'orbit/query_response'
          tags %w[orbit]
          failure [
            { code: 400, message: 'Bad request' },
            { code: 401, message: 'Unauthorized' },
            { code: 402, message: 'Payment required' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not found' },
            { code: 422, message: 'Unprocessable entity' },
            { code: 429, message: 'Too many requests' },
            { code: 502, message: 'Bad gateway' },
            { code: 504, message: 'Gateway timeout' }
          ]
        end
        params do
          requires :name, type: String, desc: 'Named query identifier'
          optional :parameters, type: Hash, default: {}, desc: 'Named query parameters'
          optional :response_format, type: String, values: %w[raw llm gql],
            default: 'raw', desc: 'Response format: raw, llm, or gql'
          optional :source_type, type: String,
            desc: 'Subtype of a request from the GitLab UI. Only `code_intelligence` has an effect. ' \
              'The API ignores the attribute for requests that do not come from a GitLab UI session.'
        end
        route_setting :tier, :premium
        route_setting :authorization, permissions: :read_orbit, boundary_type: :user
        post 'query/:name' do
          unless request.media_type == 'application/json'
            bad_request!('JSON request body required (Content-Type: application/json)')
          end

          check_orbit_query_rate_limit!

          require_enabled_namespaces!

          render_orbit_query!(
            query: {
              name: declared_params[:name],
              parameters: declared_params[:parameters]
            }.to_json,
            query_type: :named,
            user: current_user,
            format: orbit_response_format,
            request_context: orbit_request_context(source_type(frontend_subtype: params[:source_type]))
          )
        end

        desc 'Get entity context' do
          detail 'Resolves one Orbit token to a PostgreSQL summary and, optionally, its graph neighborhood. ' \
            'The entity can be a merge request, work item, CI/CD job, CI/CD pipeline, branch, or commit. ' \
            'Requests that reach token resolution count against the orbit_query rate limit; with expand, ' \
            'they run at most one billable graph query. Requires a JSON request body. The request and ' \
            'response shape can change without notice. A `tokens` array that ' \
            'does not hold exactly one string, or an `expand` value that is not the JSON boolean `true` ' \
            'or `false`, returns `400 Bad Request`. With a fine-grained personal access token, the ' \
            '`read_orbit` permission is not enough. The token also needs `read_merge_request` or ' \
            '`read_work_item` on the project or group of the entity, `read_job` on the project for a job ' \
            'and for job logs, `read_pipeline` for pipelines, `read_pipeline_test_report` for failed ' \
            'tests, `read_pipeline_job` for pipeline jobs, `read_branch` or `read_commit` for a branch or ' \
            'commit, `read_commit_diff` and `read_commit_merge_request` for the changed files and merge ' \
            'requests of a commit, and `download_code` for the changed files of a merge request. Without ' \
            'them, the entity is returned as `not_found`. The pipeline status is `null`, and linked items ' \
            'the token cannot read are left out of the summary. Discussions need ' \
            '`read_merge_request_discussion` for a merge request, `read_epic_discussion` for an epic, and ' \
            '`read_issue_discussion` for other work items. Without them, `discussions` is `null`. The ' \
            'project scope of the token applies to the entity summary only. The graph expansion is ' \
            'filtered by the access of the user, the same as for named queries. Token forms are: ' \
            '`Type[id]`, for example `MergeRequest[123]`, where `id` is the global database ID; ' \
            '`gid://gitlab/<Type>/<id>`; a merge request, issue, work item, job, pipeline, or commit URL ' \
            'on this instance, including group work item URLs under `/groups/`; `path!iid` for a merge ' \
            'request, for example `gitlab-org/gitlab!42`; `path#iid` for a work item, for example ' \
            '`gitlab-org/gitlab#7`, where the path can also be a group; `Epic[id]`, ' \
            '`gid://gitlab/Epic/<id>`, an epic URL such as `/groups/gitlab-org/-/epics/5`, or ' \
            '`group&iid`, for example `gitlab-org&5`, where `id` is the epic ID; and `path@ref` for a ' \
            'branch of the project at `path`, or for a commit SHA when no branch has that name, for ' \
            'example `gitlab-org/gitlab@main`. The supported types are `MergeRequest`, `WorkItem`, `Job`, ' \
            '`Pipeline`, `Branch`, and `Commit`. `Issue` is an alias for `WorkItem`, and the response ' \
            'reports `WorkItem`. An epic resolves to its work item in the same way: the response reports ' \
            '`WorkItem`, the ID of the work item, and `work_item_type` `epic`, and the expansion runs for ' \
            'the work item. Other types return `unsupported_type`. Summaries include these fields. For a ' \
            'merge request: title, state, author, branches, head pipeline status, merge commit, ' \
            'reviewers, linked issues, description, changed files with their diffs, failed jobs, and ' \
            'discussions. For a work item: title, state, labels, assignees, milestone, linked merge ' \
            'requests, description, and discussions. For a job: name, status, stage, failure reason, ref, ' \
            'commit, pipeline, merge request, failed tests, and log. For a pipeline: status, ref, commit, ' \
            'source, merge request, jobs, and failed jobs. Jobs come from the pipeline itself, not from ' \
            'its child pipelines. For a branch: head commit, its open or latest merge request, and its ' \
            'latest pipeline with failed jobs. For a commit: title, description, author, its latest ' \
            'pipeline, the merge requests that contain it, and changed files. Failed tests come from the ' \
            'unit test report of the job. The log of a job is its job script output, followed by its ' \
            '`after_script` output, with lines longer than 500 characters cut. The log has a size limit ' \
            'of 40 KB for a requested job and 6 KB for each failed job of a merge request, pipeline, or ' \
            'branch, and `after_script` output gets at most a quarter of it. When a part does not fit, ' \
            'runs of five or more lines that differ only in numbers or hashes, such as progress output, ' \
            'are folded into their first and last line, and only the end of that part that fits is kept. ' \
            '`...` marks where lines were left out, and for a requested job `summary.truncated` then ' \
            'includes `log`. Changed line ranges use new-file line numbers, so a deletion is reported at ' \
            'the line after it, which can be one past the end of the file. A changed file has no `lines` ' \
            'when it was deleted or its diff could not be read, and empty `lines` when its diff has no ' \
            'text lines, such as for a binary or very large file. The `diff` of a changed file has its ' \
            'first 40 diff lines, with 200 lines shared across the merge request in file order. It is ' \
            'absent for deleted, generated, binary, and very large files, and for files after the budget ' \
            'ran out. A cut diff ends with `... N more diff lines`, and `summary.truncated` then includes ' \
            '`diffs`. Lists are limited and contain only records the user can read. `summary.truncated` ' \
            'is an array with the names of the lists that were cut, for example `["reviewers"]`. It is ' \
            'empty when no list was cut. A failed job of a merge request whose failed tests were cut has ' \
            '`truncated: ["failed_tests"]`. Entries in `linked_issues` and `linked_merge_requests` are ' \
            'ordered by ID and have `type`, `id` (a string), `token`, `relation` (`CLOSES`), `iid`, ' \
            '`project_path`, and `title`. Every failure after a lookup starts returns the same ' \
            '`not_found` error, whether the record is missing or the user cannot read it. With `expand`, ' \
            'the request runs at most one graph query, using the `context_for_review`, ' \
            '`context_for_issue`, or `context_for_job` named query. Other types return ' \
            '`expansion_unsupported_type`. A request that runs one query is billed as one query. A ' \
            'failure of the expansion never fails the summary. `expansion.query` has the `name` and ' \
            '`parameters` of the query. It is present on a result and on every error except ' \
            '`expansion_unsupported_type`, including when no query ran. After `outside_graph_scope`, a ' \
            'rerun is billed and returns nothing. `expansion.error.code` is one of: ' \
            '`expansion_unsupported_type`, when the type has no expansion query; `outside_graph_scope`, ' \
            'when the entity is outside the part of the graph the user can query, which is a group where ' \
            'the user is not at least a Reporter or a group where Orbit is not turned on, and no query ' \
            'runs and nothing is billed; `billing_namespace_required`, with `message`, `deep_link` to the ' \
            'preferences of the user, and `candidates`, the groups the user can select, matching the ' \
            '`422` response of `POST /api/v4/orbit/query/:name`; or `quota_exhausted`, `timeout`, or ' \
            '`execution_error`. If `pagination.truncated` in the graph result is `false`, a missing ' \
            'center node means the entity has no readable neighbors. Otherwise, the result is unknown. ' \
            'With `response_format=llm`, the response is `text/plain`. Each entity starts with its scalar ' \
            'fields, then its graph in TOON format under an indented `graph:` label, before longer blocks ' \
            'such as the description. A graph with no nodes is left out, and a failed expansion is a ' \
            'single `graph_error=<code>` line. When a list in an entity is cut, the entity includes a ' \
            '`truncated=` line right after its scalar fields that names the incomplete lists, for example ' \
            '`truncated=reviewers,changed_files`. A failed job whose failed tests were cut has its own ' \
            '`truncated=failed_tests` line. This feature was introduced in GitLab 19.6.'
          success code: 200, model: ::API::Entities::Orbit::Context
          failure [
            { code: 400, message: 'Bad request' },
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Not found' },
            { code: 429, message: 'Too many requests' }
          ]
          tags %w[orbit]
        end
        params do
          requires :tokens, type: Array[String], coerce_with: ->(tokens) { tokens },
            desc: 'Exactly one token: Type[id], a GID, an instance URL, path!iid, path#iid, path&iid (epic), ' \
              'or path@ref (branch or commit)'
          optional :expand, types: [TrueClass, FalseClass], default: false, documentation: { type: 'Boolean' },
            desc: 'Attach the graph neighborhood of the entity. Default is `false`.'
          optional :response_format, type: String, values: %w[raw llm],
            default: 'raw', desc: 'Response format: raw or llm'
        end
        route_setting :tier, :premium
        route_setting :authorization, permissions: :read_orbit, boundary_type: :user
        route_setting :lifecycle, :experiment
        route_setting :log_safety, { unsafe: %w[tokens] }
        post :context do
          unless request.media_type == 'application/json'
            bad_request!('JSON request body required (Content-Type: application/json)')
          end

          tokens = params[:tokens]
          bad_request!('tokens must be an array of exactly one string') unless
            tokens.is_a?(Array) && tokens.one? && tokens.first.is_a?(String)

          check_orbit_query_rate_limit!
          require_enabled_namespaces!

          status 200
          format = orbit_response_format
          context = ::Analytics::Orbit::ContextService.new(
            current_user,
            tokens.first,
            expand: params[:expand],
            format: format,
            request_context: orbit_request_context(source_type),
            env: env,
            access_token: access_token
          ).execute

          present_orbit_context(context, format)
        end

        desc 'List deployed Orbit skills' do
          detail 'Lists the Orbit skills deployed with the connected knowledge graph service. The response ' \
            'includes an `ETag` header derived from the sorted skill names and versions, and a ' \
            '`Cache-Control` header set to `private, max-age=0, must-revalidate`. Sending the `ETag` ' \
            'value in the `If-None-Match` request header revalidates the list. A matching value returns ' \
            '`304 Not Modified` with no response body. This feature was introduced in GitLab 19.5.'
          success code: 200, model: ::API::Entities::Orbit::SkillCollection
          failure [
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Skills are not available' },
            { code: 429, message: 'Too many requests' },
            { code: 503, message: 'Service unavailable' },
            { code: 504, message: 'Gateway timeout' }
          ]
          tags %w[orbit]
        end
        route_setting :authorization, permissions: :read_orbit, boundary_type: :user
        route_setting :skip_orbit_entitlement, true
        get :skills do
          require_skills_available!
          check_orbit_query_rate_limit!

          result = grpc_client.list_skills(
            user: current_user,
            request_context: orbit_request_context
          )
          etag = skill_collection_etag(result['skills'])
          header 'ETag', etag
          header 'Cache-Control', SKILL_CACHE_CONTROL
          not_modified! if skill_etag_matches?(etag)

          present result, with: ::API::Entities::Orbit::SkillCollection
        rescue ::Analytics::KnowledgeGraph::GrpcClient::ConnectionError => e
          raise unless e.grpc_code == ::GRPC::Core::StatusCodes::UNIMPLEMENTED

          render_api_error!('Skills are not available', 404)
        end

        desc 'Retrieve a deployed Orbit skill' do
          detail 'Retrieves a complete deployed Orbit skill tree. HEAD requests retrieve only skill metadata. ' \
            'The response includes a `Cache-Control` header set to `private, max-age=0, must-revalidate`, ' \
            'and an `ETag` header set to `"<version>"`. Sending the current `ETag` value in the ' \
            '`If-None-Match` request header revalidates a cached skill tree. A matching value returns ' \
            '`304 Not Modified` with no response body. This feature was introduced in GitLab 19.5.'
          success code: 200, model: ::API::Entities::Orbit::Skill
          failure [
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Skill not found or skills are not available' },
            { code: 429, message: 'Too many requests' },
            { code: 503, message: 'Service unavailable' },
            { code: 504, message: 'Gateway timeout' }
          ]
          tags %w[orbit]
        end
        params do
          requires :name, type: String, regexp: /\A[a-z0-9][a-z0-9-]*\z/, desc: 'Deployed skill name'
        end
        route_setting :authorization, permissions: :read_orbit, boundary_type: :user
        route_setting :skip_orbit_entitlement, true
        get 'skills/:name' do
          require_skills_available!
          check_orbit_query_rate_limit!

          if request.head? || headers['If-None-Match'].present?
            metadata = fetch_skill(metadata_only: true)
            etag = skill_etag(metadata)
            set_skill_cache_headers!(metadata)

            not_modified! if skill_etag_matches?(etag)
            body '' if request.head?
          end

          unless request.head?
            # A stale validator deliberately costs one metadata call before this full-tree cache miss.
            result = fetch_skill
            set_skill_cache_headers!(result)

            present result, with: ::API::Entities::Orbit::Skill
          end
        end

        desc 'Retrieve a deployed Orbit skill file' do
          detail 'Retrieves a UTF-8 file from a deployed Orbit skill as raw text. It fetches `SKILL.md` ' \
            'directly or follows relative links to files in the same skill tree. The response is the ' \
            'file content, not a JSON object. Markdown files (`.md`) have the content type ' \
            '`text/markdown; charset=utf-8`. Other files have the content type `text/plain; ' \
            'charset=utf-8`. The endpoint never returns a skill file as HTML. Only exact paths listed in ' \
            'the skill manifest are available. Unknown paths return `404 Not Found`. A path with a `.` ' \
            'segment returns `404 Not Found`. A path with a `..` segment returns `400 Bad Request`. ' \
            'Malformed paths can return `400 Bad Request`. API error responses are JSON, rather than raw ' \
            'file content. Requests blocked by path traversal middleware can return a plain-text error. ' \
            'The response includes a strong `ETag` from the SHA-256 of the file and a `Cache-Control` ' \
            'header set to `private, max-age=0, must-revalidate`. Sending the `ETag` in `If-None-Match` ' \
            'returns `304 Not Modified` when the file is unchanged. `HEAD` returns the same headers ' \
            'without a body. This feature was introduced in GitLab 19.5.'
          produces %w[text/markdown text/plain]
          success code: 200
          failure [
            { code: 401, message: 'Unauthorized' },
            { code: 403, message: 'Forbidden' },
            { code: 404, message: 'Skill file not found or skills are not available' },
            { code: 429, message: 'Too many requests' },
            { code: 503, message: 'Service unavailable' },
            { code: 504, message: 'Gateway timeout' }
          ]
          tags %w[orbit]
        end
        params do
          requires :name, type: String, regexp: /\A[a-z0-9][a-z0-9-]*\z/, desc: 'Deployed skill name'
          requires :path, type: String, regexp: %r{\A[^/]+(?:/[^/]+)*\z}, desc: 'File path relative to the skill root',
            documentation: { example: 'references/usage.md' }
        end
        route_setting :authorization, permissions: :read_orbit, boundary_type: :user
        route_setting :skip_orbit_entitlement, true
        get 'skills/:name/*path', requirements: ::API::NO_FORMAT_SUFFIX_REQUIREMENT do
          require_skills_available!
          check_orbit_query_rate_limit!

          path = params[:path]
          not_found!('Skill file') if path.split('/').intersect?(%w[. ..])

          file = fetch_skill['files'].find { |entry| entry['path'] == path }
          not_found!('Skill file') unless file

          etag = %("#{file['sha256']}")
          header 'ETag', etag
          header 'Cache-Control', SKILL_CACHE_CONTROL
          not_modified! if skill_etag_matches?(etag)

          content_type(path.end_with?('.md') ? 'text/markdown; charset=utf-8' : 'text/plain; charset=utf-8')
          env['api.format'] = :binary
          body(request.head? ? '' : file['content'])
        end
      end
    end
  end
end
