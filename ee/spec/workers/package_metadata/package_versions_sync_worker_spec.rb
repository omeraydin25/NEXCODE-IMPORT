# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::PackageVersionsSyncWorker, :clean_gitlab_redis_shared_state, feature_category: :software_composition_analysis do
  let(:instance) { described_class.new }

  before do
    allow(Rails.env).to receive(:development?).and_return(false)
    allow(Gitlab).to receive(:com?).and_return(true)
    allow(PackageMetadata::Ingestion::Sync).to receive(:execute)
  end

  it { is_expected.to be_a(PackageMetadata::CronJitter) }

  it_behaves_like 'an idempotent worker'

  describe '#perform' do
    subject(:perform!) { instance.perform }

    it 'runs the package versions sync, holding the lease for the sync service lease length', :aggregate_failures do
      expect(PackageMetadata::Ingestion::Sync).to receive(:execute) do |data_type:, lease:|
        expect(data_type).to eq('package_versions')
        expect(lease.ttl).to be_within(5).of(PackageMetadata::PackageVersionSyncService.max_lease_length)
      end

      perform!
    end

    shared_examples_for 'it does not run' do
      it 'neither re-enqueues nor syncs', :aggregate_failures do
        expect(described_class).not_to receive(:perform_in)
        expect(PackageMetadata::Ingestion::Sync).not_to receive(:execute)

        perform!
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(sync_package_versions: false)
      end

      it_behaves_like 'it does not run'
    end

    context 'when running in development without PM_SYNC_IN_DEV' do
      before do
        allow(Rails.env).to receive(:development?).and_return(true)
        stub_env('PM_SYNC_IN_DEV', 'false')
      end

      it_behaves_like 'it does not run'
    end

    context 'on self-managed or Dedicated' do
      before do
        allow(Gitlab).to receive(:com?).and_return(false)
      end

      it 're-enqueues itself after the jitter offset on the cron tick', :aggregate_failures do
        expect(described_class).to receive(:perform_in).with(instance.send(:jitter_offset), true)
        expect(PackageMetadata::Ingestion::Sync).not_to receive(:execute)

        perform!
      end

      it 'runs the sync on the delayed run' do
        expect(PackageMetadata::Ingestion::Sync).to receive(:execute)

        instance.perform(true)
      end
    end

    context 'when another run holds the lease' do
      before do
        Gitlab::ExclusiveLease.new(instance.send(:lease_key), timeout: 1.minute).try_obtain
      end

      it 'does not sync' do
        expect(PackageMetadata::Ingestion::Sync).not_to receive(:execute)

        perform!
      end
    end
  end

  describe 'database health signal' do
    let(:attrs) { described_class.database_health_check_attrs }

    it 'defers on the PMDB tables the sync writes', :aggregate_failures do
      expect(described_class.defer_on_database_health_signal?).to be(true)
      expect(attrs).to include(gitlab_schema: :gitlab_pm, tables: %i[pm_published_versions pm_snapshot_years])
      expect(attrs[:tables].map { |table| Gitlab::Database::GitlabSchema.table_schema!(table.to_s) })
        .to all(eq(:gitlab_pm))
    end

    it 'resolves the schema to a database connection' do
      base_model = Gitlab::Database.schemas_to_base_models[attrs[:gitlab_schema]].first

      expect(base_model.connection.select_value('SELECT 1')).to eq(1)
    end
  end
end
