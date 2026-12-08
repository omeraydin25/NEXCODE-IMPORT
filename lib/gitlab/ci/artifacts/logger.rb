# frozen_string_literal: true

module Gitlab
  module Ci
    module Artifacts
      module Logger
        def log_artifacts_filesize(artifact_file)
          return if artifact_file.nil?

          unless artifact_file.is_a?(::Ci::Artifactable)
            raise ArgumentError, "unknown artifact file class `#{artifact_file.class}`"
          end

          ::Gitlab::ApplicationContext.push(artifact: artifact_file)
        end

        def log_artifacts_context(job)
          ::Gitlab::ApplicationContext.push(
            namespace: job&.project&.namespace,
            project: job&.project,
            job: job
          )
        end

        def log_build_dependencies(size:, count: 0)
          ::Gitlab::ApplicationContext.push(
            artifacts_dependencies_size: size,
            artifacts_dependencies_count: count
          )
        end

        def self.log_created(job_artifacts)
          Array(job_artifacts).each do |artifact|
            payload = Gitlab::ApplicationContext.current.merge(
              message: 'Artifact created',
              job_artifact_id: artifact.id,
              size: artifact.size,
              file_type: artifact.file_type,
              build_id: artifact.job_id,
              project_id: artifact.project_id
            )

            Gitlab::AppLogger.info(payload)
          end
        end

        def self.log_deleted(job_artifacts, method)
          Array(job_artifacts).each do |artifact|
            payload = Gitlab::ApplicationContext.current.merge(
              message: 'Artifact deleted',
              job_artifact_id: artifact.id,
              expire_at: artifact.expire_at,
              size: artifact.size,
              file_type: artifact.file_type,
              build_id: artifact.job_id,
              project_id: artifact.project_id,
              method: method
            )

            Gitlab::AppLogger.info(payload)
          end
        end

        def self.log_duplicate_upload(
          job, existing_artifact, outcome:, file_type:, incoming_sha256:, incoming_size:, metadata_sha256_match: nil
        )
          payload = Gitlab::ApplicationContext.current.merge(
            message: 'Duplicate artifact upload',
            duplicate_outcome: outcome.to_s,
            file_type: file_type.to_s,
            job_artifact_id: existing_artifact&.id,
            build_id: job.id,
            Labkit::Fields::GL_PROJECT_ID => job.project_id,
            runner_type: job.runner&.runner_type,
            existing_sha256: existing_artifact&.file_sha256,
            incoming_sha256: incoming_sha256,
            existing_size: existing_artifact&.size,
            incoming_size: incoming_size,
            metadata_sha256_match: metadata_sha256_match
          )

          if outcome == :conflict
            Gitlab::AppLogger.warn(payload)
          else
            Gitlab::AppLogger.info(payload)
          end
        end
      end
    end
  end
end
