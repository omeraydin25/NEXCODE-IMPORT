# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::LogicalReplicationHeartbeat, feature_category: :geo_replication do
  it 'allows only the singleton row' do
    expect { described_class.create!(id: 2, beat_at: Time.current) }
      .to raise_error(ActiveRecord::StatementInvalid, /check_geo_logical_replication_heartbeats_singleton/)
  end

  describe '.beat!' do
    it 'creates the single heartbeat row' do
      expect { described_class.beat! }.to change { described_class.count }.from(0).to(1)

      expect(described_class.first).to have_attributes(id: described_class::SINGLETON_ID)
      expect(described_class.first.beat_at).to be_within(1.minute).of(Time.current)
    end

    it 'moves the existing row forward instead of adding one' do
      create(:geo_logical_replication_heartbeat, beat_at: 10.minutes.ago)

      expect { described_class.beat! }.not_to change { described_class.count }

      expect(described_class.first.beat_at).to be_within(1.minute).of(Time.current)
    end
  end
end
