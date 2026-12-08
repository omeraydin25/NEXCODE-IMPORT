# frozen_string_literal: true

RSpec.shared_examples 'a replica comparison state' do |factory|
  describe '#mark_replica_comparison_suspected!' do
    let(:state) { create(factory) } # rubocop:disable Rails/SaveBang -- FactoryBot create, not ActiveRecord
    let(:stale_state) { described_class.find(state.id) }

    it 'defaults to none' do
      expect(state).to be_replica_comparison_none
    end

    it 'moves a none row to suspected and returns true', :aggregate_failures do
      expect(state.mark_replica_comparison_suspected!).to be(true)
      expect(state.reload).to be_replica_comparison_suspected
    end

    it 'keeps the receiver in sync without a reload', :aggregate_failures do
      state.mark_replica_comparison_suspected!

      expect(state).to be_replica_comparison_suspected
      expect(state).not_to be_replica_comparison_state_changed
    end

    it 'returns false and keeps a disagreement written by another instance', :aggregate_failures do
      stale_state
      described_class.find(state.id).replica_comparison_disagreement!

      expect(stale_state).to be_replica_comparison_none
      expect(stale_state.mark_replica_comparison_suspected!).to be(false)
      expect(state.reload).to be_replica_comparison_disagreement
    end

    it 'returns false when another instance already marked the row suspected', :aggregate_failures do
      stale_state
      described_class.find(state.id).mark_replica_comparison_suspected!

      expect(stale_state).to be_replica_comparison_none
      expect(stale_state.mark_replica_comparison_suspected!).to be(false)
      expect(state.reload).to be_replica_comparison_suspected
    end

    it 'returns false for an already suspected row', :aggregate_failures do
      state.mark_replica_comparison_suspected!

      expect(state.mark_replica_comparison_suspected!).to be(false)
      expect(state.reload).to be_replica_comparison_suspected
    end

    it 'does not mark other rows', :aggregate_failures do
      other = create(factory) # rubocop:disable Rails/SaveBang -- FactoryBot create, not ActiveRecord

      state.mark_replica_comparison_suspected!

      expect(state.reload).to be_replica_comparison_suspected
      expect(other.reload).to be_replica_comparison_none
    end

    it 'returns false without querying for an unpersisted record' do
      state = build(factory)

      expect { expect(state.mark_replica_comparison_suspected!).to be(false) }
        .not_to make_queries_matching(/UPDATE/)
    end
  end
end
