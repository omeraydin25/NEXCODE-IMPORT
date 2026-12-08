# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Metrics::ZoektRolloutSlis, feature_category: :global_search do
  let(:counter) { instance_double(Prometheus::Client::Counter, increment: nil) }
  let(:no_available_nodes_counter) { instance_double(Prometheus::Client::Counter, increment: nil) }

  before do
    allow(Gitlab::Metrics).to receive(:counter)
      .with(:search_zoekt_rollout_planning_failures_total, anything)
      .and_return(counter)
    allow(Gitlab::Metrics).to receive(:counter)
      .with(:search_zoekt_rollout_no_available_nodes_total, anything)
      .and_return(no_available_nodes_counter)
  end

  describe '.initialize_slis!' do
    it 'creates the series at zero', :aggregate_failures do
      described_class.initialize_slis!

      expect(counter).to have_received(:increment).with({}, 0)
      expect(no_available_nodes_counter).to have_received(:increment).with({}, 0)
    end
  end

  describe '.increment_planning_failure' do
    it 'increments the counter' do
      described_class.increment_planning_failure

      expect(counter).to have_received(:increment).with({}, 1)
    end
  end

  describe '.increment_no_available_nodes' do
    it 'increments the counter', :aggregate_failures do
      described_class.increment_no_available_nodes

      expect(no_available_nodes_counter).to have_received(:increment).with({}, 1)
      expect(counter).not_to have_received(:increment)
    end
  end

  describe '.observe_time_to_ready' do
    let(:histogram) { instance_double(Prometheus::Client::Histogram, observe: nil) }

    it 'observes the seconds in the time to ready histogram' do
      allow(Gitlab::Metrics).to receive(:histogram)
        .with(:search_zoekt_replica_time_to_ready_seconds, anything, {}, described_class::TIME_TO_READY_BUCKETS)
        .and_return(histogram)

      described_class.observe_time_to_ready(240.0)

      expect(histogram).to have_received(:observe).with({}, 240.0)
    end
  end

  it 'is enabled only in Sidekiq' do
    registered = Gitlab::Metrics::SliConfig.registered_classes.select { |c| c.klass == described_class }

    allow(Gitlab::Runtime).to receive_messages(sidekiq?: true, puma?: false)
    expect(registered.filter_map(&:enabled_class)).to eq([described_class])

    allow(Gitlab::Runtime).to receive_messages(sidekiq?: false, puma?: true)
    expect(registered.filter_map(&:enabled_class)).to be_empty
  end
end
