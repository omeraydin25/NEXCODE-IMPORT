# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DatabaseHealthStopSignal, feature_category: :software_composition_analysis do
  describe '#stop?' do
    subject(:signal) { described_class.new(lease, 10.seconds, 5.seconds, tables: tables) }

    let(:lease) { instance_double(Gitlab::ExclusiveLease, ttl: 10) }
    let(:tables) { %w[pm_published_versions pm_snapshot_years] }
    let(:health) { :normal }

    before do
      allow(Gitlab::Database::HealthStatus).to receive(:evaluate) { [health_signal(health)] }
    end

    def health_signal(state)
      signal_class = state == :stop ? Gitlab::Database::HealthStatus::Signals::Stop : Gitlab::Database::HealthStatus::Signals::Normal
      signal_class.new(Gitlab::Database::HealthStatus::Indicators::WalRate, reason: state.to_s)
    end

    context 'when the database is healthy' do
      it 'checks the tables on the PMDB connection and does not stop', :aggregate_failures do
        expect(signal.stop?).to be(false)
        expect(Gitlab::Database::HealthStatus).to have_received(:evaluate).with(
          an_object_having_attributes(tables: tables, connection: PackageMetadata::ApplicationRecord.connection,
            status_checker: have_attributes(id: nil, job_class_name: described_class.name)))
      end
    end

    context 'when the database is unhealthy' do
      let(:health) { :stop }

      it 'stops and keeps stopping without checking again', :aggregate_failures do
        expect(signal.stop?).to be(true)
        expect(signal.stop?).to be(true)
        expect(Gitlab::Database::HealthStatus).to have_received(:evaluate).once
      end
    end

    context 'when sync_package_versions_database_writes has never been set', :clean_gitlab_redis_feature_flag,
      stub_feature_flags: false do
      it 'logs and stops without checking the database health', :aggregate_failures do
        allow(Gitlab::AppJsonLogger).to receive(:info)

        expect([signal.stop?, signal.stop?]).to eq([true, true])
        expect(Gitlab::Database::HealthStatus).not_to have_received(:evaluate)
        expect(Gitlab::AppJsonLogger).to have_received(:info).with(
          hash_including(Labkit::Fields::CLASS_NAME => described_class.name, phase: 'database_writes_disabled')).once
      end
    end

    context 'when sync_package_versions_database_writes is disabled during the run', :request_store,
      :clean_gitlab_redis_feature_flag, stub_feature_flags: false do
      before do
        Feature.enable(:sync_package_versions_database_writes)
        allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(100.0, 160.0)
      end

      it 'sees the flip at the next check', :aggregate_failures do
        expect(signal.stop?).to be(false)

        Thread.new { Feature.disable(:sync_package_versions_database_writes) }.join

        expect(signal.stop?).to be(true)
      end
    end

    context 'when the time budget is spent' do
      let(:lease) { instance_double(Gitlab::ExclusiveLease, ttl: 4) }

      it 'stops without checking the database health', :aggregate_failures do
        expect(signal.stop?).to be(true)
        expect(Gitlab::Database::HealthStatus).not_to have_received(:evaluate)
      end
    end

    context 'when checked again within CHECK_INTERVAL' do
      before do
        allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(100.0, 159.0)
      end

      it 'reuses the last answer', :aggregate_failures do
        allow(Gitlab::Database::HealthStatus).to receive(:evaluate)
          .and_return([health_signal(:normal)], [health_signal(:stop)])

        expect([signal.stop?, signal.stop?]).to eq([false, false])
        expect(Gitlab::Database::HealthStatus).to have_received(:evaluate).once
      end
    end

    context 'when checked again after CHECK_INTERVAL' do
      before do
        allow(Gitlab::Metrics::System).to receive(:monotonic_time).and_return(100.0, 160.0)
      end

      it 'checks the database health again', :aggregate_failures do
        allow(Gitlab::Database::HealthStatus).to receive(:evaluate)
          .and_return([health_signal(:normal)], [health_signal(:stop)])

        expect([signal.stop?, signal.stop?]).to eq([false, true])
        expect(Gitlab::Database::HealthStatus).to have_received(:evaluate).twice
      end
    end
  end
end
