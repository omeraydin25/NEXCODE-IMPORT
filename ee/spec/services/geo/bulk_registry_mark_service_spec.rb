# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::BulkRegistryMarkService, feature_category: :geo_replication do
  let(:cutoff) { Time.current }
  let(:data_types) { %w[job_artifact] }
  let(:service) do
    described_class.new(geo_node_name: 'secondary', data_types: data_types, cutoff: cutoff, shard_index: 0,
      shard_count: 1, write: true)
  end

  let(:preflight) { instance_double(Gitlab::Geo::BulkRegistryMark::Preflight, check!: true) }
  let(:planner) { instance_double(Gitlab::Geo::BulkRegistryMark::Planner) }
  let(:lister) do
    instance_double(Gitlab::Geo::BulkRegistryMark::BucketLister, request_count: 3, request_seconds: 0.5)
  end

  let(:marker) { instance_double(Gitlab::Geo::BulkRegistryMark::Marker, counters: counters) }
  let(:counters) { { matched: 2, updated: 2, reset_after_recheck: 1 } }
  let(:unit) do
    Gitlab::Geo::BulkRegistryMark::Planner::Unit.new(bucket: 'artifacts', prefix: 'ab/c', skip_prefixes: ['ab/cd/x/'],
      model_ids: { 'job_artifact' => [1, 2, 3] })
  end

  let(:empty_unit) do
    Gitlab::Geo::BulkRegistryMark::Planner::Unit.new(bucket: 'artifacts', prefix: 'ab/d',
      model_ids: { 'job_artifact' => [] })
  end

  before do
    allow(Gitlab::Geo::BulkRegistryMark::Preflight).to receive(:new)
      .with(geo_node_name: 'secondary', data_types: data_types).and_return(preflight)
    allow(Gitlab::Geo::BulkRegistryMark::Planner).to receive(:new)
      .with(data_types: data_types, shard_index: 0, shard_count: 1).and_return(planner)
    allow(planner).to receive(:each_unit).and_yield(unit).and_yield(empty_unit)
    allow(Gitlab::Geo::BulkRegistryMark::BucketLister).to receive(:new).and_return(lister)
    allow(Fog::Storage).to receive(:new).and_return(:storage)
    allow(Gitlab::Geo::BulkRegistryMark::Marker).to receive(:new)
      .with(data_type: 'job_artifact', cutoff: cutoff, write: true, match_all_rows: false).and_return(marker)
    allow(lister).to receive(:list).and_return({ 'ab/cd/key' => 1 })
    allow(marker).to receive(:mark)
  end

  it 'lists each unit with ids once and marks its ids in batches' do
    stub_const("#{described_class}::BATCH_SIZE", 2)

    service.execute

    expect(lister).to have_received(:list).once
      .with('ab/c', skip_prefixes: ['ab/cd/x/'], start_after: nil, stop_before: nil)
    expect(marker).to have_received(:mark).with([1, 2], { 'ab/cd/key' => 1 })
    expect(marker).to have_received(:mark).with([3], { 'ab/cd/key' => 1 })
  end

  it 'returns the counters and listing stats', :freeze_time do
    expect(service.execute).to include(
      started_at: Time.current.utc.iso8601(6), finished_at: Time.current.utc.iso8601(6),
      shard_index: 0, shard_count: 1, write: true, units: 2, list_requests: 3, list_request_seconds: 0.5,
      counts: { 'job_artifact' => counters.merge(net_updated: 1) }
    )
  end

  it 'stops before planning when the startup checks fail, and keeps a result' do
    allow(preflight).to receive(:check!).and_raise(Gitlab::Geo::BulkRegistryMark::Preflight::Error, 'not a secondary')

    expect { service.execute }.to raise_error(Gitlab::Geo::BulkRegistryMark::Preflight::Error)
    expect(planner).not_to have_received(:each_unit)
    expect(service.result).to include(units: 0, counts: {})
  end
end
