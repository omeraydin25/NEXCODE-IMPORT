# frozen_string_literal: true

FactoryBot.define do
  factory :geo_logical_replication_heartbeat, class: '::Geo::LogicalReplicationHeartbeat' do
    id { Geo::LogicalReplicationHeartbeat::SINGLETON_ID }
    beat_at { Time.current }
  end
end
