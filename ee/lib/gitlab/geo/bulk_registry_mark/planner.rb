# frozen_string_literal: true

module Gitlab
  module Geo
    module BulkRegistryMark
      # Splits one shard's share of the bucket into listing units. Each unit is one listing request range and the model
      # ids whose keys fall in it, so a pod holds one unit's listing and ids at a time.
      #
      # Job and pipeline artifacts are keyed under the project's hashed path
      # (`<bucket prefix>/<h[0..1]>/<h[2..3]>/<h>/...`), so a unit is every project whose hash starts with the same
      # UNIT_HEX_LENGTH hex digits, and units go to shards by index modulo the shard count. A project with more
      # than LARGE_PROJECT_ARTIFACTS job artifacts is skipped in its unit's listing and planned on its own: per UTC
      # day in job id ranges for hashed keys, per directory for direct upload final paths, and one unit for its
      # pipeline artifacts.
      #
      # Merge request diffs are keyed `merge_request_diffs/mr-<merge request id>/<file>`. A unit is a 3 digit prefix of
      # the merge request id, which the database reads as id ranges; merge requests 1 to 99 get one unit each.
      class Planner
        # rubocop: disable CodeReuse/ActiveRecord -- plans across projects, artifacts and diffs; the queries only
        # make sense together, so they stay in this class
        Unit = Struct.new(:bucket, :prefix, :skip_prefixes, :start_after, :stop_before, :model_ids, keyword_init: true)

        UNIT_HEX_LENGTH = 3
        LARGE_PROJECT_ARTIFACTS = 250_000
        LISTING_RANGE_ARTIFACTS = 10_000
        BATCH_SIZE = 1_000
        # Merge request ids per external diff read. At the newest ids, pages vacuum has not marked all visible yet
        # make the index only scan read the table for most rows, so the batch stays small there too
        MERGE_REQUEST_ID_BATCH_SIZE = 1_000
        # The UTC day in a job artifact's hashed key
        DAY_SQL = "to_char(created_at AT TIME ZONE 'UTC', 'YYYY_MM_DD')"

        Error = Class.new(StandardError)

        # @note Listing "mr-123" returns merge requests 123, 1230 to 1239, 12300 to 12399 and so on, up to the
        #   largest merge request id. Ranges that start above the largest id are left out and the last one is cut
        #   at it.
        # @param [Integer] prefix a 3 digit merge request id prefix
        # @param [Integer] max_merge_request_id the largest merge request id with a diff
        # @return [Array<Range>] the merge request id ranges whose keys start with the prefix
        def self.merge_request_id_ranges(prefix, max_merge_request_id)
          max_digits = max_merge_request_id.to_s.length

          (0..[max_digits - 3, 0].max).filter_map do |exp|
            first = prefix * (10**exp)
            next if first > max_merge_request_id

            first..[((prefix + 1) * (10**exp)) - 1, max_merge_request_id].min
          end
        end

        # @note Splits one day of a large project into job id ranges of about LISTING_RANGE_ARTIFACTS artifacts.
        #   Keys sort as `<job id>/...` and `/` sorts before every digit, so ordering job ids by `"<id>/"` matches
        #   the bucket's key order. A range starts after `"<first id>."` (`.` sorts just before `/`) and stops at the
        #   next range's `"<first id>/"`.
        # @param [String] day_prefix the key prefix of the day, ending in `/`
        # @param [Hash{Integer => Integer}] artifacts_by_job job id => number of artifacts
        # @return [Array<Hash>] { start_after:, stop_before:, job_ids: }
        def self.plan_day_ranges(day_prefix, artifacts_by_job)
          ranges = []
          artifacts_by_job.keys.sort_by { |job_id| "#{job_id}/" }.each do |job_id|
            if ranges.empty? || ranges.last[:artifacts] >= LISTING_RANGE_ARTIFACTS
              ranges << { first_job: job_id, job_ids: [], artifacts: 0 }
            end

            ranges.last[:job_ids] << job_id
            ranges.last[:artifacts] += artifacts_by_job[job_id]
          end

          ranges.each_with_index.map do |range, index|
            next_range = ranges[index + 1]
            {
              start_after: index == 0 ? nil : "#{day_prefix}#{range[:first_job]}.",
              stop_before: next_range && "#{day_prefix}#{next_range[:first_job]}/",
              job_ids: range[:job_ids]
            }
          end
        end

        # @param [Array<String>] data_types keys of BulkRegistryMark::DATA_TYPES
        # @param [Integer] shard_index this pod's shard, from 0
        # @param [Integer] shard_count number of shards
        def initialize(data_types:, shard_index:, shard_count:)
          raise ArgumentError, "shard_index must be in 0...#{shard_count}" unless (0...shard_count).cover?(shard_index)

          @data_types = data_types
          @shard_index = shard_index
          @shard_count = shard_count

          check_artifacts_share_a_bucket! if data_types.include?('pipeline_artifact')
        end

        # @yieldparam [Unit] unit
        def each_unit(&block)
          return enum_for(:each_unit) unless block

          each_artifact_unit(&block) if (data_types & %w[job_artifact pipeline_artifact]).any?
          each_merge_request_diff_unit(&block) if data_types.include?('merge_request_diff')
        end

        private

        attr_reader :data_types, :shard_index, :shard_count

        def job_artifacts?
          data_types.include?('job_artifact')
        end

        def pipeline_artifacts?
          data_types.include?('pipeline_artifact')
        end

        def check_artifacts_share_a_bucket!
          job = ::JobArtifactUploader.object_store_options
          pipeline = ::Ci::PipelineArtifactUploader.object_store_options
          return if job.remote_directory == pipeline.remote_directory && job.bucket_prefix == pipeline.bucket_prefix

          raise Error, 'Pipeline artifacts must be in the same bucket and prefix as job artifacts'
        end

        def artifacts_bucket
          ::JobArtifactUploader.object_store_options.remote_directory
        end

        def with_artifacts_prefix(path)
          ::JobArtifactUploader.with_bucket_prefix(path)
        end

        def shard?(index)
          index % shard_count == shard_index
        end

        def each_artifact_unit(&block)
          hashes = shard_project_hashes

          hashes.keys.group_by { |project_id| hashes[project_id][0, UNIT_HEX_LENGTH] }.sort.each do |unit, project_ids|
            large = []
            model_ids = {}
            model_ids['job_artifact'] = [] if job_artifacts?
            model_ids['pipeline_artifact'] = [] if pipeline_artifacts?

            project_ids.each do |project_id|
              job_artifact_ids = small_project_job_artifact_ids(project_id)
              next large << project_id unless job_artifact_ids

              model_ids['job_artifact']&.concat(job_artifact_ids)
              model_ids['pipeline_artifact'].concat(pipeline_artifact_ids(project_id)) if pipeline_artifacts?
            end

            yield Unit.new(
              bucket: artifacts_bucket,
              prefix: with_artifacts_prefix("#{unit[0, 2]}/#{unit[2..]}"),
              skip_prefixes: large.map { |id| project_prefix(id) },
              model_ids: model_ids
            )

            large.each { |id| each_large_project_unit(id, project_prefix(id), &block) }
          end
        end

        # @note Only this shard's projects are kept, so a pod's memory follows its share, not the instance's
        #   project count.
        # @return [Hash{Integer => String}] project id => path hash
        def shard_project_hashes
          hashes = {}
          ::Project.each_batch(of: BATCH_SIZE) do |batch|
            batch.pluck(:id).each do |id|
              hash = Digest::SHA2.hexdigest(id.to_s)
              hashes[id] = hash if shard?(hash[0, UNIT_HEX_LENGTH].to_i(16))
            end
          end
          hashes
        end

        # @note The same hashed path JobArtifactUploader builds, so the layout has one definition. With no path
        #   segments it already ends in `/`, but that comes from File.join, so it is not relied on.
        def project_prefix(project_id)
          with_artifacts_prefix("#{::Gitlab::HashedPath.new(root_hash: project_id).to_s.chomp('/')}/")
        end

        # @note Reads the project's job artifact ids in BATCH_SIZE batches on the (project_id, id) index, so
        #   each statement stays small on a replica, where a long one can be cancelled by a recovery conflict. Stops
        #   once the project has more than LARGE_PROJECT_ARTIFACTS, so the ids it holds stay bounded.
        # @return [Array<Integer>, nil] the ids, or nil for a large project
        def small_project_job_artifact_ids(project_id)
          ids = []
          ::Ci::JobArtifact.where(project_id: project_id).each_batch(of: BATCH_SIZE) do |batch|
            ids.concat(batch.pluck(:id))
            break if ids.size > LARGE_PROJECT_ARTIFACTS
          end
          ids if ids.size <= LARGE_PROJECT_ARTIFACTS
        end

        # @note ci_pipeline_artifacts has no (project_id, id) index, so this walks the project's pipelines in
        #   batches on (project_id, id) and reads their artifacts through (pipeline_id, file_type). Each statement
        #   then reads at most BATCH_SIZE pipelines, however many artifacts the project has.
        def pipeline_artifact_ids(project_id)
          ids = []
          ::Ci::Pipeline.where(project_id: project_id).each_batch(of: BATCH_SIZE) do |batch|
            ids.concat(::Ci::PipelineArtifact.where(pipeline_id: batch.pluck(:id)).pluck(:id))
          end
          ids
        end

        def each_large_project_unit(project_id, prefix)
          each_large_project_job_artifact_unit(project_id, prefix) { |unit| yield unit } if job_artifacts?

          return unless pipeline_artifacts?

          yield Unit.new(
            bucket: artifacts_bucket,
            prefix: "#{prefix}pipelines/",
            model_ids: { 'pipeline_artifact' => pipeline_artifact_ids(project_id) }
          )
        end

        def each_large_project_job_artifact_unit(project_id, prefix)
          hashed = ::Ci::JobArtifact.where(project_id: project_id, file_final_path: nil)

          # Counts per day and job, not ids, so the plan stays small however many artifacts the project has.
          # Counted in id batches: one statement over a project with millions of artifacts can pass the
          # statement timeout, and a rerun would stop at the same project.
          by_day = Hash.new { |days, day| days[day] = Hash.new(0) }
          # The batches walk all of the project's artifacts, so their bounds come from the (project_id, id) index alone
          ::Ci::JobArtifact.where(project_id: project_id).each_batch(of: BATCH_SIZE) do |batch|
            batch.where(file_final_path: nil).group(Arel.sql(DAY_SQL), :job_id).count
              .each { |(day, job_id), count| by_day[day][job_id] += count }
          end

          by_day.sort.each do |day, artifacts_by_job|
            day_prefix = "#{prefix}#{day}/"
            self.class.plan_day_ranges(day_prefix, artifacts_by_job).each do |range|
              job_ids = range[:job_ids]
              ids = job_ids.each_slice(BATCH_SIZE).flat_map do |slice|
                hashed.where(job_id: slice).where("#{DAY_SQL} = ?", day).pluck(:id)
              end

              yield Unit.new(bucket: artifacts_bucket, prefix: day_prefix, start_after: range[:start_after],
                stop_before: range[:stop_before], model_ids: { 'job_artifact' => ids })
            end
          end

          each_final_path_unit(project_id) { |unit| yield unit }
        end

        # @note Direct upload final paths are `<project hashed path>/@final/<xx>/<yy>/<rest>`, so they are listed by
        #   their `<xx>` directory.
        # @yieldparam [Unit] unit
        def each_final_path_unit(project_id)
          ids_by_dir = Hash.new { |dirs, dir| dirs[dir] = [] }
          # Batched over all of the project's artifacts like the count above: with `file_final_path IS NOT NULL` in
          # the batch scope, PostgreSQL can walk the primary key across the whole table to find a project's first
          # final path, and finds none for a project without direct uploads
          ::Ci::JobArtifact.where(project_id: project_id).each_batch(of: BATCH_SIZE) do |batch|
            batch.where.not(file_final_path: nil).pluck(:id, :file_final_path)
              .each { |id, path| ids_by_dir[File.dirname(File.dirname(path))] << id }
          end

          ids_by_dir.sort.each do |dir, ids|
            yield Unit.new(bucket: artifacts_bucket, prefix: "#{with_artifacts_prefix(dir)}/",
              model_ids: { 'job_artifact' => ids })
          end
        end

        def each_merge_request_diff_unit
          bucket = ::ExternalDiffUploader.object_store_options.remote_directory
          key_prefix = ::ExternalDiffUploader.with_bucket_prefix('merge_request_diffs/mr-')
          max_merge_request_id = ::MergeRequestDiff.maximum(:merge_request_id).to_i

          ([nil] + (100..999).to_a).each_with_index do |prefix, index|
            next unless shard?(index)

            if prefix.nil?
              (1..99).each do |merge_request_id|
                ids = diff_ids(merge_request_id..merge_request_id)
                next if ids.empty?

                yield Unit.new(bucket: bucket, prefix: "#{key_prefix}#{merge_request_id}/",
                  model_ids: { 'merge_request_diff' => ids })
              end
            else
              ranges = self.class.merge_request_id_ranges(prefix, max_merge_request_id)
              yield Unit.new(bucket: bucket, prefix: "#{key_prefix}#{prefix}",
                model_ids: { 'merge_request_diff' => diff_ids(*ranges) })
            end
          end
        end

        # @note Reads each range in batches of MERGE_REQUEST_ID_BATCH_SIZE merge request ids, as an index only scan
        #   on (merge_request_id, id). A `stored_externally` filter would read every diff row from the heap; the
        #   marker keeps only external diffs and counts the others as `not_replicable`.
        def diff_ids(*merge_request_id_ranges)
          merge_request_id_ranges.flat_map do |range|
            range.step(MERGE_REQUEST_ID_BATCH_SIZE).flat_map do |first|
              batch = first..[first + MERGE_REQUEST_ID_BATCH_SIZE - 1, range.end].min
              ::MergeRequestDiff.where(merge_request_id: batch).pluck(:id)
            end
          end
        end
        # rubocop: enable CodeReuse/ActiveRecord
      end
    end
  end
end
