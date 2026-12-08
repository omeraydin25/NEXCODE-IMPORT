# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::SystemCheck::DatabaseReplicationEnabledCheck, :silence_stdout, feature_category: :geo_replication do
  include ::EE::GeoHelpers

  subject(:database_replication_enabled_check) { described_class.new }

  describe '#check?' do
    context  'with geo_postgresql_replication_agnostic disabled' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: false)
      end

      it "returns false when replication is disabled" do
        stub_database_state(replication_enabled: false)

        expect(database_replication_enabled_check.check?).to be_falsey
      end

      it "returns true when replication is enabled" do
        stub_database_state

        expect(database_replication_enabled_check.check?).to be_truthy
      end
    end

    context 'with geo_postgresql_replication_agnostic enabled' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: true)
      end

      it "returns false when replication is disabled" do
        stub_database_state(replication_enabled: false)

        expect(database_replication_enabled_check.check?).to be_falsey
      end

      it "returns true when replication is enabled" do
        stub_database_state

        expect(database_replication_enabled_check.check?).to be_truthy
      end
    end
  end

  context 'when logical replication is in use' do
    let(:subscribed) { true }
    let(:subscriber_status) do
      instance_double(Gitlab::Geo::LogicalReplication::SubscriberStatus, subscribed?: subscribed, problems: [])
    end

    before do
      stub_feature_flags(geo_postgresql_replication_agnostic: true)
      allow(Gitlab::Geo::LogicalReplication::SubscriberStatus).to receive(:new).and_return(subscriber_status)
      allow_next_instance_of(::Gitlab::Geo::HealthCheck) do |health_check|
        allow(health_check).to receive(:logical_replication_mode?).and_return(true)
      end
    end

    it 'check? returns true when the database is subscribed' do
      expect(database_replication_enabled_check.check?).to be true
    end

    context 'without a subscription' do
      let(:subscribed) { false }

      it 'check? returns false' do
        expect(database_replication_enabled_check.check?).to be false
      end

      it 'show_error points to the subscription create task' do
        expect(database_replication_enabled_check).to receive(:try_fixing_it).with(
          [Gitlab::Geo::HealthCheck::Logical::CREATE_SUBSCRIPTION_HINT]
        )
        expect(database_replication_enabled_check).not_to receive(:for_more_information)

        database_replication_enabled_check.show_error
      end
    end
  end

  context 'with the feature flag disabled and the database not in recovery' do
    before do
      stub_feature_flags(geo_postgresql_replication_agnostic: false)
      stub_current_geo_node(create(:geo_node))
      allow(ApplicationRecord.database).to receive(:recovery?).and_return(false)
      allow_next_instance_of(::Gitlab::Geo::HealthCheck::Streaming) do |streaming|
        allow(streaming).to receive(:enabled?).and_return(false)
      end
    end

    it 'keeps the physical behaviour without reading subscriber status' do
      expect(Gitlab::Geo::LogicalReplication::SubscriberStatus).not_to receive(:new)

      expect(database_replication_enabled_check.check?).to be false
    end
  end

  describe '#show_error' do
    context 'with geo_postgresql_replication_agnostic disabled' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: false)
      end

      it 'shows errors when replication is disabled' do
        stub_database_state(replication_enabled: false)

        expect(database_replication_enabled_check).to receive(:try_fixing_it)
        expect(database_replication_enabled_check).to receive(:for_more_information)

        database_replication_enabled_check.show_error
      end
    end

    context 'with geo_postgresql_replication_agnostic enabled' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: true)
      end

      it 'shows the setup hint and the docs link when replication is disabled' do
        stub_database_state(replication_enabled: false)

        expect(database_replication_enabled_check).to receive(:try_fixing_it)
          .with([Gitlab::Geo::HealthCheck::Streaming::SETUP_HINT])
        expect(database_replication_enabled_check).to receive(:for_more_information)
          .with(end_with('/help/administration/geo/setup/database.md'))

        database_replication_enabled_check.show_error
      end
    end
  end

  def stub_database_state(replication_enabled: true)
    allow_next_instance_of(::Gitlab::Geo::HealthCheck) do |health_check|
      allow(health_check).to receive_messages(replication_enabled?: replication_enabled,
        logical_replication_mode?: false)
    end
  end
end
