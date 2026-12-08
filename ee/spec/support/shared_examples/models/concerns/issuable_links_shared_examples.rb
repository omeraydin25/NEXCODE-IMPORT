# frozen_string_literal: true

RSpec.shared_examples 'issuables that can block or be blocked' do
  describe '.issuable_type' do
    it { expect(described_class.issuable_type).to eq(issuable_type) }
  end

  describe '.inverse_link_type' do
    it 'returns the inverse type of link' do
      expect(described_class.inverse_link_type('relates_to')).to eq('relates_to')
      expect(described_class.inverse_link_type('is_blocked_by')).to eq('is_blocked_by')
      expect(described_class.inverse_link_type('blocks')).to eq('is_blocked_by')
    end
  end

  describe '.blocking_issuables_ids_for' do
    it 'returns blocking issuables ids' do
      create(factory_class, source: blocking_issuable_1, target: blocked_issuable_1, link_type: ::IssuableLink::TYPE_BLOCKS)
      create(factory_class, source: blocking_issuable_2, target: blocked_issuable_1, link_type: ::IssuableLink::TYPE_BLOCKS)

      blocking_ids = described_class.blocking_issuables_ids_for(blocked_issuable_1)

      expect(blocking_ids).to match_array([blocking_issuable_1.id, blocking_issuable_2.id])
    end
  end

  context 'blocking issuables count' do
    before_all do
      create(factory_class, source: blocking_issuable_1, target: blocked_issuable_1, link_type: ::IssuableLink::TYPE_BLOCKS)
      create(factory_class, source: blocking_issuable_1, target: blocked_issuable_2, link_type: ::IssuableLink::TYPE_BLOCKS)
      create(factory_class, source: blocking_issuable_2, target: blocked_issuable_3, link_type: ::IssuableLink::TYPE_BLOCKS)
    end

    describe '.blocking_issuables_for_collection' do
      it 'returns blocking issues count grouped by issue id' do
        grouping_row = "blocking_#{issuable_type}_id"

        results = described_class.blocking_issuables_for_collection([blocking_issuable_1, blocking_issuable_2])

        expect(results.find { |link| link[grouping_row] == blocking_issuable_1.id }.count).to eq(2)
        expect(results.find { |link| link[grouping_row] == blocking_issuable_2.id }.count).to eq(1)
      end
    end

    describe '.blocked_issuables_for_collection' do
      it 'returns blocked issues count grouped by issue id' do
        grouping_row = "blocked_#{issuable_type}_id"

        results = described_class.blocked_issuables_for_collection([blocked_issuable_1, blocked_issuable_2, blocked_issuable_3])

        expect(results.find { |link| link[grouping_row] == blocked_issuable_1.id }.count).to eq(1)
        expect(results.find { |link| link[grouping_row] == blocked_issuable_1.id }.count).to eq(1)
        expect(results.find { |link| link[grouping_row] == blocked_issuable_1.id }.count).to eq(1)
      end
    end

    describe '.blocking_links_to_open_issuables' do
      def close(issuable)
        issuable.class.id_in(issuable.id).update_all(state_id: ::Issuable::STATE_ID_MAP[:closed])
      end

      it 'returns the blocks links from the sources to open issuables, also from a closed source' do
        close(blocking_issuable_1)

        expect(described_class.blocking_links_to_open_issuables([blocking_issuable_1.id]).map(&:target))
          .to contain_exactly(blocked_issuable_1, blocked_issuable_2)
      end

      it 'does not return a link to a closed issuable' do
        close(blocked_issuable_3)

        expect(described_class.blocking_links_to_open_issuables([blocking_issuable_2.id])).to be_empty
      end

      it 'does not return a link to an issuable that is a source too' do
        expect(described_class.blocking_links_to_open_issuables([blocking_issuable_2.id, blocked_issuable_3.id]))
          .to be_empty
      end

      it 'does not return a link that blocks a source' do
        expect(described_class.blocking_links_to_open_issuables([blocked_issuable_1.id])).to be_empty
      end

      it 'does not return a relates_to link' do
        create(factory_class,
          source: blocked_issuable_1, target: blocking_issuable_2, link_type: ::IssuableLink::TYPE_RELATES_TO)

        expect(described_class.blocking_links_to_open_issuables([blocked_issuable_1.id])).to be_empty
      end
    end

    describe '.blocking_issuables_count_for' do
      it 'returns blocked issues count for single issue' do
        blocking_count = described_class.blocking_issuables_count_for(blocking_issuable_1)

        expect(blocking_count).to eq(2)
      end
    end
  end
end
