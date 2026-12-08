# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Artifacts::Logger do
  before do
    Gitlab::ApplicationContext.push(feature_category: 'test', caller_id: 'caller')
  end

  describe '.log_created' do
    it 'logs information about created artifact' do
      artifact_1 = create(:ci_job_artifact, :archive)
      artifact_2 = create(:ci_job_artifact, :metadata)
      artifacts = [artifact_1, artifact_2]

      artifacts.each do |artifact|
        expect(Gitlab::AppLogger).to receive(:info).with(
          hash_including(
            message: 'Artifact created',
            job_artifact_id: artifact.id,
            size: artifact.size,
            file_type: artifact.file_type,
            build_id: artifact.job_id,
            project_id: artifact.project_id,
            'correlation_id' => an_instance_of(String),
            'meta.feature_category' => 'test',
            'meta.caller_id' => 'caller'
          )
        )
      end

      described_class.log_created(artifacts)
    end
  end

  describe '.log_deleted' do
    it 'logs information about deleted artifacts' do
      artifact_1 = create(:ci_job_artifact, :archive, :expired)
      artifact_2 = create(:ci_job_artifact, :archive)
      artifacts = [artifact_1, artifact_2]
      method = 'Foo#method'

      artifacts.each do |artifact|
        expect(Gitlab::AppLogger).to receive(:info).with(
          hash_including(
            message: 'Artifact deleted',
            job_artifact_id: artifact.id,
            expire_at: artifact.expire_at,
            size: artifact.size,
            file_type: artifact.file_type,
            build_id: artifact.job_id,
            project_id: artifact.project_id,
            method: method,
            'correlation_id' => an_instance_of(String),
            'meta.feature_category' => 'test',
            'meta.caller_id' => 'caller'
          )
        )
      end

      described_class.log_deleted(artifacts, method)
    end
  end

  describe '.log_duplicate_upload' do
    let_it_be(:runner) { create(:ci_runner, :instance) }
    let_it_be(:job) { create(:ci_build, runner: runner) }
    let_it_be(:existing_artifact) { create(:ci_job_artifact, :archive, job: job, file_sha256: 'a' * 64) }

    it 'logs an ignored duplicate at info level', :aggregate_failures do
      expect(Gitlab::AppLogger).to receive(:info).with(
        hash_including(
          message: 'Duplicate artifact upload',
          duplicate_outcome: 'ignored',
          file_type: 'archive',
          job_artifact_id: existing_artifact.id,
          build_id: job.id,
          Labkit::Fields::GL_PROJECT_ID => job.project_id,
          runner_type: 'instance_type',
          existing_sha256: 'a' * 64,
          incoming_sha256: 'a' * 64,
          existing_size: existing_artifact.size,
          incoming_size: 123,
          metadata_sha256_match: nil,
          'correlation_id' => an_instance_of(String),
          'meta.feature_category' => 'test',
          'meta.caller_id' => 'caller'
        )
      )

      described_class.log_duplicate_upload(
        job, existing_artifact,
        outcome: :ignored, file_type: 'archive', incoming_sha256: 'a' * 64, incoming_size: 123
      )
    end

    it 'logs a conflict at warn level with the metadata comparison' do
      expect(Gitlab::AppLogger).to receive(:warn).with(
        hash_including(
          message: 'Duplicate artifact upload',
          duplicate_outcome: 'conflict',
          job_artifact_id: existing_artifact.id,
          incoming_sha256: 'b' * 64,
          metadata_sha256_match: true
        )
      )

      described_class.log_duplicate_upload(
        job, existing_artifact,
        outcome: :conflict, file_type: 'archive', incoming_sha256: 'b' * 64, incoming_size: 123,
        metadata_sha256_match: true
      )
    end

    context 'without a stored artifact or a runner' do
      let_it_be(:job_without_runner) { create(:ci_build) }

      it 'logs nil for the stored artifact and runner fields' do
        expect(Gitlab::AppLogger).to receive(:warn).with(
          hash_including(
            duplicate_outcome: 'conflict',
            job_artifact_id: nil,
            runner_type: nil,
            existing_sha256: nil,
            existing_size: nil
          )
        )

        described_class.log_duplicate_upload(
          job_without_runner, nil,
          outcome: :conflict, file_type: 'archive', incoming_sha256: 'b' * 64, incoming_size: 123
        )
      end
    end
  end
end
