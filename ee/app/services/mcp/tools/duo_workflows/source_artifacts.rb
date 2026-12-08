# frozen_string_literal: true

module Mcp
  module Tools
    module DuoWorkflows
      # Reads the merge requests, work items and pipelines a session was started from (`SOURCE` links).
      # The link fields can be resolved for one session per GraphQL operation, so each session
      # needs its own operation.
      module SourceArtifacts
        SOURCES_QUERY = ::Mcp::Tools::Base::GraphqlTool.load_graphql(
          'duo_workflows/get_duo_session_sources.query.graphql'
        )
        SOURCES_OPERATION_NAME = 'duoWorkflowWorkflows'
        EMPTY_SOURCES = {
          'source_merge_requests' => [].freeze,
          'source_work_items' => [].freeze,
          'source_pipelines' => [].freeze
        }.freeze

        # A session genuinely has no source, and a source read that failed (timeout, rate limit,
        # any GraphQL error), both return EMPTY_SOURCES. Callers that need to tell those apart
        # check this flag, the same way HISTORY_UNREADABLE signals an unreadable message history.
        SOURCES_UNREADABLE_KEY = 'source_artifacts_unreadable'

        # Only a handful of source artifact links exist per session in practice (the session's
        # starting point), unlike the created_* connections, so a small fixed limit is enough.
        SOURCES_LIMIT = 5

        private

        def source_artifacts(workflow_global_id)
          result = GitlabSchema.execute(
            SOURCES_QUERY,
            variables: {
              workflowId: workflow_global_id,
              artifactLimit: SOURCES_LIMIT
            },
            context: execution_context
          )

          workflow = result.dig('data', SOURCES_OPERATION_NAME, 'nodes', 0)
          return EMPTY_SOURCES.merge(SOURCES_UNREADABLE_KEY => true) if result['errors'].present? || workflow.nil?

          {
            'source_merge_requests' => source_links(workflow, 'mergeRequestLinks', 'mergeRequest'),
            'source_work_items' => source_links(workflow, 'workItemLinks', 'workItem'),
            'source_pipelines' => source_pipelines(workflow)
          }
        end

        def source_links(workflow, connection, artifact_field)
          workflow.dig(connection, 'nodes').to_a.filter_map do |link|
            artifact = link[artifact_field]
            next unless artifact

            {
              'id' => artifact['id'],
              'iid' => artifact['iid'].to_i,
              'title' => artifact['title'],
              'url' => artifact['webUrl']
            }
          end
        end

        def source_pipelines(workflow)
          workflow.dig('pipelineLinks', 'nodes').to_a.filter_map do |link|
            pipeline = link['pipeline']
            next unless pipeline

            {
              'id' => GlobalID.parse(pipeline['id'])&.model_id.to_i,
              'iid' => pipeline['iid'].to_i,
              'status' => pipeline['status'].to_s.downcase,
              'url' => Gitlab::Utils.append_path(Gitlab.config.gitlab.base_url, pipeline['path'])
            }
          end
        end
      end
    end
  end
end
