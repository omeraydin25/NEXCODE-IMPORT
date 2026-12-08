# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Zoekt::RetiringReplicaService, :freeze_time, feature_category: :global_search do
  let_it_be_with_reload(:enabled_namespace) { create(:zoekt_enabled_namespace) }
  let_it_be_with_reload(:full_node) { create(:zoekt_node, total_bytes: 100, used_bytes: 80) }
  let_it_be_with_reload(:retiring_replica) do
    create(:zoekt_replica, :ready, zoekt_enabled_namespace: enabled_namespace, retiring_at: 1.hour.ago)
  end

  let_it_be(:retiring_index) do
    create(:zoekt_index, :ready, node: full_node, replica: retiring_replica, zoekt_enabled_namespace: enabled_namespace)
  end

  let(:logger) { instance_double(::Search::Zoekt::Logger) }

  subject(:execute) { described_class.execute }

  before do
    allow(::Search::Zoekt::Logger).to receive(:build).and_return(logger)
    allow(logger).to receive(:info)
  end

  def create_replacement(state:, created_at: Time.current)
    create(:zoekt_replica, zoekt_enabled_namespace: enabled_namespace, state: state, created_at: created_at)
  end

  context 'when the replacement is ready' do
    let_it_be(:replacement) do
      create(:zoekt_replica, :ready, zoekt_enabled_namespace: enabled_namespace)
    end

    it 'deletes the retiring replica and keeps the replacement', :aggregate_failures do
      expect(logger).to receive(:info).with(hash_including(
        'message' => 'Deleted retiring Zoekt replica after its replacement became ready',
        'replica_id' => retiring_replica.id))

      execute

      expect(Search::Zoekt::Replica.exists?(retiring_replica.id)).to be(false)
      expect(Search::Zoekt::Replica.exists?(replacement.id)).to be(true)
    end

    it 'leaves the retiring index to be deleted like an evicted one' do
      execute

      expect(Search::Zoekt::Index.pending_removal).to include(retiring_index)
    end

    context 'when the replacement is on an offline node' do
      before do
        create(:zoekt_index, :ready, node: create(:zoekt_node, :offline), replica: replacement,
          zoekt_enabled_namespace: enabled_namespace)
      end

      it 'keeps the retiring replica' do
        execute

        expect(Search::Zoekt::Replica.exists?(retiring_replica.id)).to be(true)
      end
    end

    context 'when a repository on the replacement is not ready' do
      let_it_be(:project) { create(:project) }
      let_it_be(:replacement_index) do
        create(:zoekt_index, :ready, replica: replacement, zoekt_enabled_namespace: enabled_namespace)
      end

      let_it_be_with_reload(:replacement_repository) do
        create(:zoekt_repository, project: project, zoekt_index: replacement_index, state: :failed)
      end

      # Pending covers the daily retry of failed repositories.
      where(replacement_state: %i[failed pending initializing])

      with_them do
        it 'keeps the retiring replica while it has that project ready' do
          replacement_repository.update!(state: replacement_state)
          create(:zoekt_repository, project: project, zoekt_index: retiring_index, state: :ready)

          execute

          expect(Search::Zoekt::Replica.exists?(retiring_replica.id)).to be(true)
        end
      end

      it 'deletes the retiring replica when it has that project failed too' do
        create(:zoekt_repository, project: project, zoekt_index: retiring_index, state: :failed)

        expect { execute }.to change { Search::Zoekt::Replica.exists?(retiring_replica.id) }.from(true).to(false)
      end
    end
  end

  context 'when the replacement is not ready yet' do
    before do
      retiring_replica.update!(retiring_at: 50.hours.ago)
      create_replacement(state: :pending, created_at: 49.hours.ago)
    end

    it 'keeps waiting however long the replacement takes' do
      expect { execute }.not_to change { retiring_replica.reload.retiring_at }
    end

    it 'keeps waiting when the node is back under the high watermark' do
      full_node.update!(used_bytes: 50)

      expect { execute }.not_to change { retiring_replica.reload.retiring_at }
    end
  end

  context 'when no replacement has been placed yet' do
    it 'keeps waiting while the node is over the high watermark' do
      expect { execute }.not_to change { retiring_replica.reload.retiring_at }
    end

    it 'cancels the move once the node is back under the high watermark' do
      full_node.update!(used_bytes: 50)

      expect(logger).to receive(:info).with(hash_including(
        'message' => 'Cancelled Zoekt namespace move because no node of the replica is over the high watermark'))

      expect { execute }.to change { retiring_replica.reload.retiring_at }.to(nil)
    end
  end

  context 'when the namespace has another replica from before the move' do
    before do
      enabled_namespace.update!(number_of_replicas_override: 2)
      create_replacement(state: :ready, created_at: 3.days.ago)
    end

    it 'keeps waiting for a replacement while the node is over the high watermark' do
      expect { execute }.not_to change { retiring_replica.reload.retiring_at }
    end

    it 'cancels the move once the node is back under the high watermark' do
      full_node.update!(used_bytes: 50)

      expect(logger).to receive(:info).with(hash_including(
        'message' => 'Cancelled Zoekt namespace move because no node of the replica is over the high watermark'))

      expect { execute }.to change { retiring_replica.reload.retiring_at }.to(nil)
    end

    context 'when the move has its own replacement' do
      before do
        retiring_replica.update!(retiring_at: 50.hours.ago)
      end

      it 'keeps waiting while the replacement is not ready' do
        create_replacement(state: :pending, created_at: 49.hours.ago)

        expect { execute }.not_to change { retiring_replica.reload.retiring_at }
      end
    end
  end

  context 'when more replicas are retiring than one batch holds' do
    let_it_be(:other_namespace) { create(:zoekt_enabled_namespace) }
    # Inserted after retiring_replica but retiring for longer, so only the ordering picks it first.
    let_it_be(:oldest_retiring) do
      create(:zoekt_replica, :ready, zoekt_enabled_namespace: other_namespace, retiring_at: 2.hours.ago)
    end

    before do
      stub_const("#{described_class}::BATCH_SIZE", 1)
      create(:zoekt_replica, :ready, zoekt_enabled_namespace: enabled_namespace)
      create(:zoekt_replica, :ready, zoekt_enabled_namespace: other_namespace)
    end

    it 'finishes the oldest move first', :aggregate_failures do
      newer_id = retiring_replica.id
      oldest_id = oldest_retiring.id

      execute

      expect(Search::Zoekt::Replica.exists?(oldest_id)).to be(false)
      expect(Search::Zoekt::Replica.exists?(newer_id)).to be(true)
    end
  end

  context 'when the namespace needs more replicas than are ready' do
    before do
      enabled_namespace.update!(number_of_replicas_override: 2)
      create_replacement(state: :ready)
      create_replacement(state: :pending)
    end

    it 'keeps the retiring replica' do
      execute

      expect(Search::Zoekt::Replica.exists?(retiring_replica.id)).to be(true)
    end
  end
end
