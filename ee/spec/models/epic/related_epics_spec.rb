# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }

  describe '#related_epics' do
    let_it_be_with_reload(:epic) { create(:epic) }

    let_it_be(:user) { create(:user) }
    let_it_be(:public_epic) { create(:epic) }
    let_it_be(:confidential_epic) { create(:epic, :confidential) }
    let_it_be(:sub_epic) { create(:epic, group: create(:group, parent: epic.group)) }
    let_it_be(:private_epic) { create(:epic, group: create(:group, :private)) }

    before_all do
      epic.group.add_reporter(user)
    end

    context 'when epics feature is enabled' do
      before_all do
        [public_epic, confidential_epic, sub_epic, private_epic].each do |source_epic|
          create(:related_epic_link, source: source_epic, target: epic)
        end
      end

      before do
        stub_licensed_features(epics: true)
      end

      it 'returns readable related epics of the epic' do
        expect(epic.related_epics(user)).to contain_exactly(public_epic, sub_epic)
      end

      context 'when epic is a new record' do
        let(:new_epic) { build(:epic, group: group) }

        it { expect(new_epic.related_epics(user)).to be_empty }
      end
    end

    context 'when epics feature is disabled' do
      before do
        stub_licensed_features(epics: false)
      end

      it 'returns empty result' do
        expect(epic.related_epics(user)).to be_empty
      end
    end
  end

  describe '#epic_link_type' do
    let_it_be(:source_epic) { create(:epic, group: group) }
    let_it_be(:target_epic) { create(:epic, group: group) }
    let_it_be(:epic_link) { create(:related_epic_link, link_type: ::IssuableLink::TYPE_BLOCKS, source: source_epic, target: target_epic) }

    before_all do
      group.add_developer(user)
    end

    before do
      stub_licensed_features(epics: true, related_epics: true)
    end

    it 'returns nil if link_type attributes are not available' do
      expect(source_epic.epic_link_type).to be_nil
    end

    it 'returns link type value for sources' do
      related_epics = source_epic.related_epics(user)

      expect(related_epics.first.epic_link_type).to eq ::IssuableLink::TYPE_BLOCKS
    end

    it 'returns inverse link type value for targets' do
      related_epics = target_epic.related_epics(user)

      expect(related_epics.first.epic_link_type).to eq ::IssuableLink::TYPE_IS_BLOCKED_BY
    end
  end

  describe '#blocked_by_epics_for' do
    let_it_be(:user) { create(:user) }
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:epic) { create(:epic, group: group) }
    let_it_be(:blocking_epic_1) { create(:epic, group: group) }
    let_it_be(:other_group_blocking_epic) { create(:epic, group: create(:group, :private)) }
    let_it_be(:blocking_epic_2) { create(:epic, group: group) }
    let_it_be(:confidential_blocking_epic) { create(:epic, :confidential, group: group) }
    let_it_be(:related_epic) { create(:epic, group: group) }
    let_it_be(:closed_blocking_epic) { create(:epic, group: group, state: :closed) }

    before do
      stub_licensed_features(epics: true, related_epics: true)
    end

    before_all do
      create(:related_epic_link, source: blocking_epic_1, target: epic, link_type: IssuableLink::TYPE_BLOCKS)
      create(:related_epic_link, source: other_group_blocking_epic, target: epic, link_type: IssuableLink::TYPE_BLOCKS)
      create(:related_epic_link, source: blocking_epic_2, target: epic, link_type: IssuableLink::TYPE_BLOCKS)
      create(:related_epic_link, source: confidential_blocking_epic, target: epic, link_type: IssuableLink::TYPE_BLOCKS)
      create(:related_epic_link, source: epic, target: related_epic, link_type: IssuableLink::TYPE_RELATES_TO)
      create(:related_epic_link, source: closed_blocking_epic, target: epic, link_type: IssuableLink::TYPE_BLOCKS)
    end

    context 'when user can read epics' do
      it 'returns blocked epics' do
        group.add_developer(user)
        other_group_blocking_epic.group.add_developer(user)

        expect(epic.blocked_by_epics_for(user)).to match_array([blocking_epic_1, blocking_epic_2, other_group_blocking_epic, confidential_blocking_epic])
      end
    end

    context 'when user cannot read epic' do
      it 'returns empty array' do
        expect(epic.blocked_by_epics_for(user)).to be_empty
      end
    end

    context 'when user cannot read some spics' do
      it 'returns only epics that user can read' do
        guest = create(:user)
        group.add_guest(guest)

        expect(epic.blocked_by_epics_for(guest)).to match_array([blocking_epic_1, blocking_epic_2])
      end
    end
  end

  describe '#linked_items_count' do
    let_it_be(:epic1) { create(:epic, group: group) }
    let_it_be(:epic2) { create(:epic, group: group) }
    let_it_be(:epic3) { create(:epic, group: group) }
    let_it_be(:epic4) { build(:epic, group: group) }

    it 'returns number of epics linked to the epic' do
      create(:related_epic_link, source: epic1, target: epic2)
      create(:related_epic_link, source: epic1, target: epic3)

      expect(epic1.linked_items_count).to eq(2)
      expect(epic2.linked_items_count).to eq(1)
      expect(epic3.linked_items_count).to eq(1)
      expect(epic4.linked_items_count).to eq(0)
    end
  end
end
