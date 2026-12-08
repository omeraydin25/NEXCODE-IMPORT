# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Turns drift-check policies into project batch jobs.
    # A project that several policies cover is enqueued once, so one scheduler
    # has to see every policy that may share a project.
    class SettingsDriftCheckScheduler
      include EvaluationErrorHandling

      PROJECT_BATCH = 100
      ID_BATCH = 1_000

      attr_reader :failed_policy_ids, :attempted_count, :last_error

      def initialize(organization:, govern_policy_id: nil)
        @organization = organization
        @govern_policy_id = govern_policy_id
        @seen_ids = Set.new
        @pending_ids = []
        @failed_policy_ids = []
        @attempted_count = 0
        @opt_in = PolicyOptIn.new(organization)
      end

      # @note Each policy is checked against the opt-in of its own container.
      def schedule(policies)
        groups = groups_of(policies)

        policies.each do |policy|
          next unless @opt_in.active?(policy, groups[policy.namespace_id])

          @attempted_count += 1
          collect_projects_of(policy)
          enqueue_full_batches
        end
      end

      def flush
        enqueue(@pending_ids.shift(PROJECT_BATCH)) while @pending_ids.any?
      end

      private

      attr_reader :organization, :govern_policy_id

      def groups_of(policies)
        namespace_ids = policies.filter_map(&:namespace_id).uniq
        return {} if namespace_ids.empty?

        ::Group.in_organization(organization).id_in(namespace_ids).index_by(&:id)
      end

      # @note A policy that fails with a temporary error is left for a retry,
      #   with none of its projects enqueued.
      def collect_projects_of(policy)
        handle_evaluation_failures(govern_policy_id: policy.id) do
          ids = scoped_project_ids(policy).reject { |id| @seen_ids.include?(id) }

          @seen_ids.merge(ids)
          @pending_ids.concat(ids)
        end
      rescue *RETRIABLE_ERRORS => e
        @failed_policy_ids << policy.id
        @last_error = e
      end

      def scoped_project_ids(policy)
        ids = []
        ScopedProjectsResolver.new(policy).each_candidate_batch(of: ID_BATCH) do |projects|
          ids.concat(projects.pluck_primary_key)
        end

        ids
      end

      def enqueue_full_batches
        enqueue(@pending_ids.shift(PROJECT_BATCH)) while @pending_ids.size >= PROJECT_BATCH
      end

      def enqueue(project_ids)
        ProjectBatchSettingsDriftCheckWorker.perform_async(organization.id, project_ids, govern_policy_id)
      end
    end
  end
end
