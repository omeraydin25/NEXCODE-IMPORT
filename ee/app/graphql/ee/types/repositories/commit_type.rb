# frozen_string_literal: true

module EE
  module Types
    module Repositories
      module CommitType
        extend ActiveSupport::Concern

        # The finder's own bound: a request counts across its batches, so it can
        # never ask the finder for more than the finder accepts in one call.
        MAX_AGENT_SESSIONS_PER_REQUEST = ::Ai::DuoWorkflows::CommitSessionsFinder::MAX_IDS

        prepended do
          field :agent_sessions, ::Types::Ai::DuoWorkflows::CommitAgentSessionConnectionType,
            null: true,
            connection: true,
            description: 'GitLab Duo Agent Platform sessions that the current user can read and that the ' \
              'commit names in its `Duo-Session:` trailers. ' \
              'The trailers are not verified against the sessions, and a session might belong to another project. ' \
              "At most #{MAX_AGENT_SESSIONS_PER_REQUEST} sessions can be resolved across all commits in one request. " \
              'Returns no sessions when the project does not track sessions in commits. ' \
              'Toggled by the `commit_agent_sessions` feature flag. Returns no sessions when the flag is disabled.',
            experiment: { milestone: '19.7' }
        end

        # @note Filtered with the node type's own authorization (policy and granular
        #   token) before the connection is built, so `count` matches `nodes`.
        def agent_sessions
          # Checked here as well as in the finder, so a disabled request neither parses trailers nor counts.
          return [] unless ::Feature.enabled?(:commit_agent_sessions, current_user)

          count_agent_session_ids!

          # A fork and its upstream share SHAs, so a batch holds one project's commits.
          BatchLoader::GraphQL.for(object).batch(key: object.project_id) do |commits, loader|
            sessions = ::Ai::DuoWorkflows::CommitSessionsFinder
              .new(current_user: current_user, commits: commits).execute

            commits.each do |commit|
              readable = sessions.fetch(commit.id, []).select do |workflow|
                ::Types::Ai::DuoWorkflows::WorkflowType.authorized?(workflow, context)
              end

              loader.call(commit, readable)
            end
          end
        end

        private

        # @note Counts distinct ids on the context, which every commit in the request
        #   shares. Only a commit whose ids would pass the limit fails, and its ids are
        #   not counted, so commits that fit the remaining budget still resolve.
        def count_agent_session_ids!
          seen = context[:commit_agent_session_ids] ||= Set.new
          new_ids = object.agent_session_ids.reject { |id| seen.include?(id) }

          if seen.size + new_ids.size > MAX_AGENT_SESSIONS_PER_REQUEST
            raise ::Gitlab::Graphql::Errors::LimitError,
              "\"agentSessions\" can resolve at most #{MAX_AGENT_SESSIONS_PER_REQUEST} sessions in one request."
          end

          seen.merge(new_ids)
        end
      end
    end
  end
end
