# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::RegistryBlobLocationBackfillCronWorker, :geo, :clean_gitlab_redis_shared_state, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  let(:lfs_replicator) { Geo::LfsObjectReplicator }
  let(:job_artifact_replicator) { Geo::JobArtifactReplicator }

  subject(:worker) { described_class.new }

  before do
    allow(Gitlab::Geo).to receive(:blob_replicator_classes).and_return([lfs_replicator, job_artifact_replicator])
    allow(Geo::RegistryBlobLocationBackfillWorker).to receive(:perform_with_capacity)
  end

  context 'on a secondary' do
    before do
      stub_secondary_site
    end

    it 'enqueues the backfill for each blob replicator' do
      worker.perform

      expect(Geo::RegistryBlobLocationBackfillWorker).to have_received(:perform_with_capacity).with('lfs_object')
      expect(Geo::RegistryBlobLocationBackfillWorker).to have_received(:perform_with_capacity).with('job_artifact')
    end

    it 'skips replicators that are done' do
      Gitlab::Geo::RegistryBlobLocationBackfillCursor.new('lfs_object').mark_done!

      worker.perform

      expect(Geo::RegistryBlobLocationBackfillWorker).not_to have_received(:perform_with_capacity).with('lfs_object')
      expect(Geo::RegistryBlobLocationBackfillWorker).to have_received(:perform_with_capacity).with('job_artifact')
    end

    it 'skips registry classes without a blob_path column' do
      allow(Geo::LfsObjectRegistry).to receive(:column_names)
        .and_return(Geo::LfsObjectRegistry.column_names - ['blob_path'])

      worker.perform

      expect(Geo::RegistryBlobLocationBackfillWorker).not_to have_received(:perform_with_capacity).with('lfs_object')
      expect(Geo::RegistryBlobLocationBackfillWorker).to have_received(:perform_with_capacity).with('job_artifact')
    end
  end

  context 'when not on a secondary' do
    it 'does nothing on a primary' do
      stub_primary_site

      worker.perform

      expect(Geo::RegistryBlobLocationBackfillWorker).not_to have_received(:perform_with_capacity)
    end

    it 'does nothing when Geo is disabled' do
      worker.perform

      expect(Geo::RegistryBlobLocationBackfillWorker).not_to have_received(:perform_with_capacity)
    end
  end
end
