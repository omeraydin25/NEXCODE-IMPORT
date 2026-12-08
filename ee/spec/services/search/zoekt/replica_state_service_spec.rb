# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Zoekt::ReplicaStateService, feature_category: :global_search do
  subject(:service) { described_class.new }

  let_it_be_with_reload(:replica) { create(:zoekt_replica) }
  let_it_be(:enabled_namespace) { replica.zoekt_enabled_namespace }
  let_it_be(:node_1) { create(:zoekt_node) }
  let_it_be(:node_2) { create(:zoekt_node) }
  let_it_be_with_reload(:idx_1) do
    create(:zoekt_index, zoekt_enabled_namespace: enabled_namespace, node: node_1, replica: replica)
  end

  let_it_be_with_reload(:idx_2) do
    create(:zoekt_index, zoekt_enabled_namespace: enabled_namespace, node: node_2, replica: replica)
  end

  describe '.execute' do
    let(:replica_state_service) { instance_double(::Search::Zoekt::ReplicaStateService) }

    it 'delegates to a new instance' do
      expect(described_class).to receive(:new).and_return(replica_state_service)
      expect(replica_state_service).to receive(:execute)

      described_class.execute
    end
  end

  describe '#execute' do
    context 'when all the indices for a replica are marked as ready' do
      before do
        replica.indices.update_all(state: :ready)
      end

      it 'marks the replica as ready and records when' do
        replica.pending!

        travel_to(1.hour.from_now) do
          expect { service.execute }.to change { replica.reload.state }.from('pending').to('ready')
          expect(replica.updated_at).to eq(Time.current)
        end
      end

      describe 'time to ready metric' do
        before do
          allow(::Gitlab::Metrics::ZoektRolloutSlis).to receive(:observe_time_to_ready)
        end

        it 'observes the seconds since enrollment when the replica is ready for the first time' do
          replica.zoekt_enabled_namespace.update_column(:created_at, 2.hours.ago)
          created_at = 1.hour.ago
          replica.update_columns(created_at: created_at, updated_at: created_at)

          service.execute

          expect(::Gitlab::Metrics::ZoektRolloutSlis).to have_received(:observe_time_to_ready)
            .once.with(be_within(5).of(2.hours.to_f))
        end

        it 'does not observe a replica that was ready before' do
          replica.update_columns(created_at: 2.hours.ago, updated_at: 1.hour.ago)

          service.execute

          expect(::Gitlab::Metrics::ZoektRolloutSlis).not_to have_received(:observe_time_to_ready)
        end
      end
    end

    context 'when one of the indices for the replica is not ready' do
      before do
        idx_1.ready!
        idx_2.pending!
      end

      it 'marks the replica as pending and records when' do
        replica.ready!

        travel_to(1.hour.from_now) do
          expect { service.execute }.to change { replica.reload.state }.from('ready').to('pending')
          expect(replica.updated_at).to eq(Time.current)
        end
      end

      it 'leaves a pending replica untouched and does not observe it', :aggregate_failures do
        replica.pending!
        allow(::Gitlab::Metrics::ZoektRolloutSlis).to receive(:observe_time_to_ready)

        travel_to(1.hour.from_now) do
          expect { service.execute }.not_to change { replica.reload.attributes }
        end

        expect(::Gitlab::Metrics::ZoektRolloutSlis).not_to have_received(:observe_time_to_ready)
      end
    end
  end
end
