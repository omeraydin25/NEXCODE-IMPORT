# frozen_string_literal: true

module Vulnerabilities
  class ProcessGroupArchivedEventsWorker
    include Gitlab::EventStore::Subscriber
    include Gitlab::Utils::StrongMemoize

    idempotent!
    deduplicate :until_executing, including_scheduled: true
    data_consistency :always

    feature_category :vulnerability_management

    BATCH_SIZE = 100

    # Queues the archived attribute updates for the projects with vulnerability records in the archived or
    # unarchived group's subtree.
    #
    # @param event [Namespaces::Groups::GroupArchivedEvent]
    # @return [void]
    def handle_event(event)
      return unless event.data[:group_id]

      namespace_id = event.data[:group_id]
      batch_statistics_jobs = batch_statistics_jobs?(namespace_id)

      cursor = { current_id: namespace_id, depth: [namespace_id] }
      iterator = Gitlab::Database::NamespaceEachBatch.new(namespace_class: Group, cursor: cursor)

      iterator.each_batch(of: BATCH_SIZE) do |ids, _new_cursor|
        Project.in_namespace(ids).each_batch(of: BATCH_SIZE) do |project_batch|
          reads_projects, statistics_projects = projects_with_records(project_batch)

          bulk_schedule_vulnerability_reads_worker(reads_projects)

          if batch_statistics_jobs
            schedule_vulnerability_statistics_worker_for_batch(statistics_projects, namespace_id)
          else
            bulk_schedule_vulnerability_statistics_worker(statistics_projects)
          end
        end
      end

      NamespaceStatistics::RecalculateNamespaceStatisticsWorker.perform_in(6.hours, namespace_id)
      nil
    end

    private

    # @param project_batch [ActiveRecord::Relation<Project>]
    # @return [Array(Array<Project>, Array<Project>)] the projects with reads to update, and with statistics to update
    # @note `has_vulnerabilities` can be false for a project that has rows, so the rows are checked too. Projects
    #   with the setting stay in, so the change only adds projects to the ones queued before.
    def projects_with_records(project_batch)
      project_ids = project_batch.pluck_primary_key
      flagged_ids = project_batch.has_vulnerabilities.pluck_primary_key

      reads_ids = (flagged_ids + Vulnerabilities::Read.project_ids_with_reads(project_ids)).to_set
      statistics_ids = (flagged_ids + Vulnerabilities::Statistic.project_ids_with_statistics(project_ids)).to_set
      projects = Project.id_in(reads_ids | statistics_ids).to_a

      [projects.select { |project| reads_ids.include?(project.id) },
        projects.select { |project| statistics_ids.include?(project.id) }]
    end

    # Checks the batching feature flag on the archived group. Old Sidekiq nodes run a list of ids as one project,
    # so it goes on only after the deploy finishes.
    #
    # @param group_id [Integer]
    # @return [Boolean]
    def batch_statistics_jobs?(group_id)
      Feature.enabled?(:batch_group_archive_vulnerability_statistics_jobs, Group.actor_from_id(group_id))
    end

    # The filter can leave a batch empty, which queues nothing. The group context keeps the batched job
    # findable by root namespace, as the per-project jobs are.
    #
    # @param projects [Array<Project>]
    # @param group_id [Integer]
    # @return [void]
    def schedule_vulnerability_statistics_worker_for_batch(projects, group_id)
      project_ids = projects.map(&:id)
      return if project_ids.empty?

      with_context(namespace: archived_group(group_id)) do
        Vulnerabilities::UpdateArchivedAttributeOfVulnerabilityStatisticsWorker.perform_async(project_ids)
      end
    end

    # @param group_id [Integer]
    # @return [Group, nil]
    def archived_group(group_id)
      strong_memoize(:archived_group) { Group.find_by_id(group_id) }
    end

    def bulk_schedule_vulnerability_reads_worker(projects)
      Vulnerabilities::UpdateArchivedAttributeOfVulnerabilityReadsWorker
        .bulk_perform_async_with_contexts(
          projects,
          arguments_proc: ->(project) { project.id },
          context_proc: ->(project) { { project: project } }
        )
    end

    def bulk_schedule_vulnerability_statistics_worker(projects)
      Vulnerabilities::UpdateArchivedAttributeOfVulnerabilityStatisticsWorker
        .bulk_perform_async_with_contexts(
          projects,
          arguments_proc: ->(project) { project.id },
          context_proc: ->(project) { { project: project } }
        )
    end
  end
end
