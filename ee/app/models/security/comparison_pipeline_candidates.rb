# frozen_string_literal: true

module Security
  # Picks the target branch pipelines the MR security comparison can use. A pipeline that has not
  # completed qualifies only through a completed or manual same-project descendant, which is where
  # selection can find its security reports.
  class ComparisonPipelineCandidates
    # Ci::CreateDownstreamPipelineService::MAX_NESTED_CHILDREN, plus one level for pipeline execution policies.
    MAX_DESCENDANT_DEPTH = 3

    def initialize(project)
      @project = project
    end

    # @param pipelines [Array<Ci::Pipeline>] newest first within each SHA
    # @return [Array<Ci::Pipeline>] up to MAX_CHECKED_PIPELINES_FOR_SECURITY_REPORT_COMPARISON candidates per SHA
    def filter(pipelines)
      with_completed_descendant = pipeline_ids_with_completed_descendant(not_completed_within_limit(pipelines))

      pipelines
        .select { |pipeline| completed?(pipeline) || with_completed_descendant.include?(pipeline.id) }
        .group_by(&:sha)
        .flat_map { |_sha, candidates| candidates.first(limit) }
    end

    private

    attr_reader :project

    def limit
      ::MergeRequest::MAX_CHECKED_PIPELINES_FOR_SECURITY_REPORT_COMPARISON
    end

    def completed?(pipeline)
      ::Ci::HasStatus::COMPLETED_WITH_MANUAL_STATUSES.include?(pipeline.status)
    end

    # @note Pipelines older than the limit-th completed one of their SHA can't make the cut.
    def not_completed_within_limit(pipelines)
      pipelines.group_by(&:sha).flat_map do |_sha, sha_pipelines|
        cutoff = sha_pipelines.each_index.select { |index| completed?(sha_pipelines[index]) }[limit - 1]

        sha_pipelines.first(cutoff || sha_pipelines.size).reject { |pipeline| completed?(pipeline) }
      end
    end

    # @note One plain lookup per level, by source_pipeline_id and by the p_ci_pipelines primary key, so plans
    #   don't depend on fan-out estimates. A correlated multi-level join can rescan a project's sources per pipeline.
    # @return [Set<Integer>] ids of the given pipelines with a completed or manual descendant
    def pipeline_ids_with_completed_descendant(pipelines)
      root_ids = pipelines.to_h { |pipeline| [pipeline.id, pipeline.id] }
      found = Set.new

      MAX_DESCENDANT_DEPTH.times do
        break if root_ids.empty?

        sources = child_sources(root_ids.keys)
        break if sources.empty?

        completed_ids = completed_pipeline_ids(sources)

        root_ids = sources.each_with_object({}) do |(source_pipeline_id, pipeline_id, _partition_id), next_root_ids|
          root_id = root_ids[source_pipeline_id]
          if completed_ids.include?(pipeline_id)
            found << root_id
          else
            next_root_ids[pipeline_id] = root_id
          end
        end
        root_ids.reject! { |_pipeline_id, root_id| found.include?(root_id) }
      end

      found
    end

    # @note Splits the parents in halves until each lookup fits in MAX_PLUCK rows. A single parent with more
    #   children than that, in any project, is checked against an arbitrary MAX_PLUCK of them.
    #   Filters by project in Ruby, so the lookup reads only the source_pipeline_id index.
    def child_sources(parent_ids)
      sources = ::Ci::Sources::Pipeline
        .where(source_pipeline_id: parent_ids)
        .limit(::ApplicationRecord::MAX_PLUCK)
        .pluck(:source_pipeline_id, :pipeline_id, :partition_id, :project_id)

      if sources.size < ::ApplicationRecord::MAX_PLUCK || parent_ids.one?
        return sources.filter_map { |source| source.first(3) if source.last == project.id }
      end

      parent_ids.each_slice(parent_ids.size.fdiv(2).ceil).flat_map { |half| child_sources(half) }
    end

    def completed_pipeline_ids(sources)
      sources.each_slice(::ApplicationRecord::MAX_PLUCK).each_with_object(Set.new) do |slice, ids|
        ids.merge(
          ::Ci::Pipeline
            .where(id: slice.map(&:second), partition_id: slice.map(&:third).uniq)
            .where(status: ::Ci::HasStatus::COMPLETED_WITH_MANUAL_STATUSES)
            .limit(slice.size)
            .pluck(:id)
        )
      end
    end
  end
end
