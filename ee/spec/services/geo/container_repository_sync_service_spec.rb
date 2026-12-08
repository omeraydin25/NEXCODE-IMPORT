# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::ContainerRepositorySyncService, :geo, feature_category: :geo_replication do
  include ::EE::GeoHelpers
  include ExclusiveLeaseHelpers

  let_it_be(:secondary, freeze: true) { create(:geo_node) }

  let(:registry) { create(:geo_container_repository_registry) }
  let(:container_repository) { registry.container_repository }
  let(:lease_key) { "#{Geo::ContainerRepositorySyncService::LEASE_KEY}:#{container_repository.id}" }
  let(:lease_uuid) { 'uuid' }

  subject { described_class.new(container_repository) }

  before do
    stub_current_geo_node(secondary)
  end

  context 'lease handling' do
    before do
      stub_exclusive_lease(lease_key, lease_uuid)
    end

    it 'returns the lease when sync succeeds' do
      registry

      expect_to_cancel_exclusive_lease(lease_key, lease_uuid)

      allow_any_instance_of(Geo::ContainerRepositorySync).to receive(:execute)

      subject.execute
    end

    it 'returns the lease when sync fails' do
      allow_any_instance_of(Geo::ContainerRepositorySync).to receive(:execute)
        .and_raise(StandardError)

      expect_to_cancel_exclusive_lease(lease_key, lease_uuid)

      subject.execute
    end

    it 'skips syncing repositories if cannot obtain a lease' do
      stub_exclusive_lease_taken(lease_key)

      expect_any_instance_of(Geo::ContainerRepositorySync).not_to receive(:execute)

      subject.execute
    end
  end

  describe '#execute' do
    it 'fails registry record if there was exception' do
      allow_any_instance_of(Geo::ContainerRepositorySync)
        .to receive(:execute).and_raise 'Sync Error'

      described_class.new(registry.container_repository).execute

      expect(registry.reload.failed?).to be_truthy
    end

    it 'fails registry record and saves the error if primary_api_url is not configured' do
      allow_any_instance_of(Geo::ContainerRepositorySync)
        .to receive(:execute).and_raise(::Gitlab::Configs::MissingConfig, "option 'primary_api_url' not defined")

      described_class.new(registry.container_repository).execute

      expect(registry.reload.failed?).to be_truthy
      expect(registry.reload.last_sync_failure).to include("option 'primary_api_url' not defined")
    end

    it 'tracks exception' do
      error = StandardError.new('Sync Error')

      stub_registry_replication_config(enabled: true, primary_api_url: 'https://foo')
      allow_any_instance_of(Geo::ContainerRepositorySync)
        .to receive(:execute).and_raise(error)

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        error,
        {
          container_repository_name: container_repository.name,
          project_path: container_repository.project.full_path,
          project_id: container_repository.project_id,
          primary_api_url: 'https://foo'
        }
      )

      described_class.new(registry.container_repository).execute
    end

    it 'fails the registry record with the aggregated per-tag failures' do
      sync = instance_double(Geo::ContainerRepositorySync)
      failures = [{ tag: 'v1.0', error_class: 'StandardError' }]
      error = ::Geo::Errors::ContainerRepositorySyncError.new(failures, 3)

      allow(Geo::ContainerRepositorySync).to receive(:new).and_return(sync)
      allow(sync).to receive(:execute).and_raise(error)

      expect(::Geo::ContainerRepositorySyncWorker).not_to receive(:perform_async)

      described_class.new(registry.container_repository).execute

      expect(registry.reload).to have_attributes(
        failed?: true,
        retry_count: 1,
        last_sync_failure: 'Container repository sync failed: 1 of 3 tags failed to sync: v1.0'
      )
    end

    it 'finishes registry record if there was no exception' do
      expect_any_instance_of(Geo::ContainerRepositorySync)
        .to receive(:execute)

      described_class.new(registry.container_repository).execute

      expect(registry.reload.synced?).to be_truthy
    end

    it 'finishes registry record if there was no exception and registy does not exist' do
      expect_any_instance_of(Geo::ContainerRepositorySync)
        .to receive(:execute)

      described_class.new(container_repository).execute

      registry = Geo::ContainerRepositoryRegistry.find_by(container_repository_id: container_repository.id)

      expect(registry.synced?).to be_truthy
    end

    context 'when a failing sync is retried' do
      let(:sync) { instance_double(Geo::ContainerRepositorySync) }

      before do
        allow(Geo::ContainerRepositorySync).to receive(:new).and_return(sync)
        allow(sync).to receive(:execute).and_raise('Sync Error')
      end

      it 'widens the retry backoff across attempts instead of pinning it' do
        # Two failures leave retry_count at 2 and retry_at in the delay(2) window, not
        # retry_count 1 in delay(1). Asserting the count also shows execute no longer
        # routes through pending, which resets it. Assert the window, never the delay.
        freeze_time do
          described_class.new(container_repository).execute
          described_class.new(container_repository).execute

          registry.reload
          seconds_until_retry = (registry.retry_at - Time.current).round

          expect(registry.retry_count).to eq(2)
          expect(seconds_until_retry).to be_between(31, 118)
        end
      end
    end
  end

  context 'reschedules sync due to race condition instead of waiting for backfill' do
    describe '#mark_sync_as_successful' do
      context 'when UpdatedEvent was processed during a sync' do
        it 'reschedules the sync' do
          expect(::Geo::ContainerRepositorySyncWorker)
            .to receive(:perform_async)
            .with(container_repository.id)
            .once

          expect_any_instance_of(registry.class)
            .to receive(:synced!)
            .once
            .and_call_original

          registry.pending!

          subject.send(:mark_sync_as_successful)
        end
      end
    end

    describe '#fail_registry_sync!' do
      context 'when UpdatedEvent was processed during a failing sync' do
        it 'leaves the registry pending and reschedules the sync' do
          sync = instance_double(Geo::ContainerRepositorySync)

          allow(Geo::ContainerRepositorySync).to receive(:new).and_return(sync)
          allow(sync).to receive(:execute) do
            Geo::ContainerRepositoryRegistry.find(registry.id).pending!

            raise 'Sync Error'
          end

          expect(::Geo::ContainerRepositorySyncWorker)
            .to receive(:perform_async)
            .with(container_repository.id)
            .once

          subject.execute

          expect(registry.reload.pending?).to be_truthy
        end
      end

      context 'when the registry fails to start' do
        it 'fails the registry with a retry time and does not reschedule', :aggregate_failures do
          allow(subject).to receive(:registry).and_return(registry)
          allow(registry).to receive(:start!).and_raise(StandardError, 'Start Error')

          expect(::Geo::ContainerRepositorySyncWorker).not_to receive(:perform_async)

          subject.sync_repository

          expect(registry.reload).to have_attributes(
            failed?: true,
            retry_count: 1,
            retry_at: be_present,
            last_sync_failure: 'Container repository sync failed: Start Error'
          )
        end
      end
    end
  end
end
