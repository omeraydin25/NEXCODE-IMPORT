# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::RegistryBlobLocationBackfillWorker, :geo, :clean_gitlab_redis_shared_state, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  let(:replicable_name) { 'lfs_object' }
  let(:cursor) { Gitlab::Geo::RegistryBlobLocationBackfillCursor.new(replicable_name) }

  let_it_be_with_reload(:secondary) { create(:geo_node) }

  subject(:job) { described_class.new }

  before do
    stub_current_geo_node(secondary)
  end

  it 'uses a Geo queue' do
    expect(job.sidekiq_options_hash).to include('queue_namespace' => :geo)
  end

  describe '#perform_work' do
    it 'processes one batch through the service' do
      service = instance_double(Geo::RegistryBlobLocationBackfillService)

      expect(Geo::RegistryBlobLocationBackfillService)
        .to receive(:new).with(Geo::LfsObjectReplicator, batch_size: 250).and_return(service)
      expect(service).to receive(:execute)

      job.perform_work(replicable_name)
    end

    it 'propagates errors from the service' do
      error = StandardError.new('boom')
      allow_next_instance_of(Geo::RegistryBlobLocationBackfillService) do |service|
        allow(service).to receive(:execute).and_raise(error)
      end

      expect { job.perform_work(replicable_name) }.to raise_error(error)
    end
  end

  describe '#perform' do
    before do
      secondary.update!(files_max_capacity: 10)
      job.jid = 'backfill-job'
    end

    it 'does not re-enqueue when the service raises' do
      error = StandardError.new('boom')
      allow_next_instance_of(Geo::RegistryBlobLocationBackfillService) do |service|
        allow(service).to receive(:execute).and_raise(error)
      end

      expect(job).to receive(:perform_work).with(replicable_name).and_call_original
      expect(described_class).not_to receive(:perform_async)

      expect { job.perform(replicable_name) }.to raise_error(error)
    end
  end

  describe '#remaining_work_count' do
    before do
      secondary.update!(files_max_capacity: 100)
    end

    it 'is 0 when the replicator is done' do
      create(:geo_lfs_object_registry, :synced)
      cursor.mark_done!

      expect(job.remaining_work_count(replicable_name)).to eq(0)
    end

    it 'estimates the batches between the cursor and the highest registry ID' do
      registry = create(:geo_lfs_object_registry, :synced)
      cursor.claim_range(registry.id - 625)

      expect(job.remaining_work_count(replicable_name)).to eq(3)
    end

    it 'is at least 1 until a batch has marked the replicator done' do
      registry = create(:geo_lfs_object_registry, :synced)
      cursor.claim_range(registry.id + 5000)

      expect(job.remaining_work_count(replicable_name)).to eq(1)
    end

    it 'queries the highest registry ID once per job' do
      create(:geo_lfs_object_registry, :synced)

      expect(Geo::LfsObjectRegistry).to receive(:maximum).with(:id).once.and_call_original

      2.times { job.remaining_work_count(replicable_name) }
    end

    it 'is capped at max_running_jobs' do
      registry = create(:geo_lfs_object_registry, :synced)
      cursor.claim_range(registry.id - 50_000)
      secondary.update!(files_max_capacity: 6)

      expect(job.remaining_work_count(replicable_name)).to eq(3)
    end
  end

  describe '#max_running_jobs' do
    it 'is half of files_max_capacity' do
      secondary.update!(files_max_capacity: 10)

      expect(job.max_running_jobs).to eq(5)
    end

    it 'is at least 1' do
      secondary.update!(files_max_capacity: 1)

      expect(job.max_running_jobs).to eq(1)
    end

    it 'is 0 when files_max_capacity is 0' do
      secondary.update!(files_max_capacity: 0)

      expect(job.max_running_jobs).to eq(0)
    end

    it 'is 0 without a current node' do
      stub_current_geo_node(nil)

      expect(job.max_running_jobs).to eq(0)
    end
  end
end
