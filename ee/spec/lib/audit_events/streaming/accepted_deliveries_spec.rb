# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AuditEvents::Streaming::AcceptedDeliveries, :clean_gitlab_redis_shared_state, feature_category: :audit_events do
  let_it_be(:group_destination) { create(:audit_events_group_external_streaming_destination) }
  let_it_be(:instance_destination) { create(:audit_events_instance_external_streaming_destination) }

  let(:group_member) { "group_destination:#{group_destination.id}" }
  let(:instance_member) { "instance_destination:#{instance_destination.id}" }

  describe '.member_for' do
    it 'keeps group and instance destinations with the same ID apart', :aggregate_failures do
      expect(described_class.member_for(group_destination)).to eq(group_member)
      expect(described_class.member_for(instance_destination)).to eq(instance_member)
    end
  end

  describe '.record and .for' do
    it 'returns the destinations that accepted each event', :aggregate_failures do
      described_class.record(group_destination => %w[1 2], instance_destination => %w[2])

      expect(described_class.for(%w[1 2 3])).to eq(
        '1' => Set[group_member],
        '2' => Set[group_member, instance_member],
        '3' => Set[]
      )
    end

    it 'expires the record with the stream retention, so it outlives every redelivery' do
      described_class.record(group_destination => %w[1])

      ttl = Gitlab::Redis::SharedState.with { |redis| redis.ttl('audit_events:streaming:nats:accepted:1') }

      expect(ttl).to be_within(5).of(AuditEvents::Streaming::NatsStreamProvisioner::MAX_AGE.to_i)
    end
  end

  describe '.for' do
    it 'returns an empty hash without calling Redis when there are no events' do
      expect(Gitlab::Redis::SharedState).not_to receive(:with)

      expect(described_class.for([])).to eq({})
    end

    it 'logs and returns an empty hash when Redis fails' do
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(Redis::CannotConnectError)

      expect(Gitlab::ErrorTracking).to receive(:log_exception).with(kind_of(Redis::CannotConnectError))

      expect(described_class.for(%w[1])).to eq({})
    end
  end

  describe '.record' do
    it 'does not call Redis when no destination accepted an event' do
      expect(Gitlab::Redis::SharedState).not_to receive(:with)

      described_class.record(group_destination => [])
    end

    it 'logs and does not raise when Redis fails' do
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(Redis::CannotConnectError)

      expect(Gitlab::ErrorTracking).to receive(:log_exception).with(kind_of(Redis::CannotConnectError))

      expect { described_class.record(group_destination => %w[1]) }.not_to raise_error
    end
  end
end
