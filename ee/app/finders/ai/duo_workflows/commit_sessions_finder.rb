# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Sessions named by the `Duo-Session:` trailers of a batch of commits that
    # the viewer can read. The per-commit cap is applied by
    # `Commit#agent_session_ids`; the batch is bounded here.
    class CommitSessionsFinder
      TooManySessionsError = Class.new(StandardError)

      # A full page of commits at the per-commit cap. The ids are
      # committer-controlled, so every caller gets this bound.
      MAX_IDS = 1000
      # Each row is a cold page read, so a query of this size stays near the
      # 100 ms guideline. The preloads use the same slice size, so no query
      # in a call takes more than this many ids.
      IDS_PER_QUERY = 100

      def initialize(current_user:, commits:)
        @current_user = current_user
        @commits = commits
      end

      # @return [Hash{String => Array<Workflow>}] readable sessions by commit SHA, in trailer order;
      #   every commit has a key, empty when the flag is off or there is no viewer
      # @raise [TooManySessionsError] when the commits name more than MAX_IDS distinct sessions
      def execute
        # Every read_duo_workflow rule needs a signed-in user, so skip the lookup.
        return empty_result unless current_user && ::Feature.enabled?(:commit_agent_sessions, current_user)

        ids_by_sha = commits.to_h { |commit| [commit.id, commit.agent_session_ids] }
        ids = ids_by_sha.values.flatten.uniq
        raise TooManySessionsError, "at most #{MAX_IDS} sessions can be resolved at once" if ids.size > MAX_IDS
        return ids_by_sha.transform_values { [] } if ids.empty?

        candidates = candidates_by_sha(ids_by_sha, load_workflows(ids))
        candidates.values.flatten.uniq.each_slice(IDS_PER_QUERY) { |slice| preload(slice) }

        candidates.transform_values { |ws| ws.select { |w| readable?(w) } }
      end

      private

      attr_reader :current_user, :commits

      def empty_result
        commits.to_h { |commit| [commit.id, []] }
      end

      def load_workflows(ids)
        ids.each_slice(IDS_PER_QUERY).flat_map do |slice|
          ::Ai::DuoWorkflows::Workflow.id_in(slice).to_a
        end.index_by(&:id)
      end

      # @return [Hash{String => Array<Workflow>}] each commit's project sessions, in trailer order
      # @note Group sessions never write a trailer, so a nil project_id is dropped here.
      #   The projects a commit can reach are bounded by Commit::MAX_AGENT_SESSIONS;
      #   the policy preloaders keep the per-project cost batched past that.
      def candidates_by_sha(ids_by_sha, workflows)
        commits.to_h do |commit|
          candidates = ids_by_sha.fetch(commit.id).filter_map { |id| workflows[id] }

          [commit.id, candidates.select(&:project_id)]
        end
      end

      # @note Runs after the project filter, so dropped sessions cost one row read and nothing more.
      def preload(workflows)
        # `user` for the owner check in `read_duo_workflow`; the routes for `web_url`.
        ActiveRecord::Associations::Preloader.new(
          records: workflows,
          associations: [:user, { project: [:route, { namespace: :route }] }]
        ).call
        # Loads what the project policy reads once for every project in the batch,
        # including the cascading Duo setting the policy resolves per project.
        projects = workflows.filter_map(&:project).uniq
        ::Preloaders::Projects::CascadingSettingPreloader.new(projects, :duo_features_enabled).execute
        ::Ai::DuoWorkflows::WorkflowPolicyPreloader.new(workflows, current_user).execute
      end

      def readable?(workflow)
        Ability.allowed?(current_user, :read_duo_workflow, workflow)
      end
    end
  end
end
