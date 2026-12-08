# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from epic_spec.rb by topic
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  describe 'scopes' do
    let_it_be(:confidential_epic) { create(:epic, confidential: true, group: group, title: 'Foo 1') }
    let_it_be(:public_epic) { create(:epic, group: group, title: 'Foo 2') }

    describe '.public_only' do
      it 'only returns public epics' do
        expect(described_class.public_only).to eq([public_epic])
      end
    end

    describe '.confidential' do
      it 'only returns confidential epics' do
        expect(described_class.confidential).to eq([confidential_epic])
      end
    end

    describe '.not_confidential_or_in_groups' do
      it 'returns only epics which are either not confidential or in the group' do
        create(:epic, confidential: true)

        expect(described_class.not_confidential_or_in_groups(group)).to match_array([confidential_epic, public_epic])
      end
    end

    describe 'relative position scopes' do
      let_it_be(:board) { create(:epic_board) }
      let_it_be(:other_board) { create(:epic_board) }
      let_it_be(:epic1) { create(:epic) }
      let_it_be(:epic2) { create(:epic) }
      let_it_be(:epic3) { create(:epic) }

      let_it_be(:position1) { create(:epic_board_position, epic: epic1, epic_board: board, relative_position: 20) }
      let_it_be(:position2) { create(:epic_board_position, epic: epic2, epic_board: board, relative_position: 10) }
      let_it_be(:position3) { create(:epic_board_position, epic: epic3, epic_board: board, relative_position: 20) }
      # this position should be ignored because it's for other board:
      let_it_be(:position5) { create(:epic_board_position, epic: confidential_epic, epic_board: other_board, relative_position: 5) }

      describe '.order_relative_position_on_board' do
        it 'returns epics ordered by position on the board, null last' do
          epics = described_class.join_board_position(board.id).order_relative_position_on_board(board.id)

          expect(epics).to eq([epic2, epic3, epic1, public_epic, confidential_epic])
        end
      end

      describe 'without_board_position' do
        it 'returns only epics which do not have position set for the board' do
          epics = described_class.join_board_position(board.id).without_board_position(board.id)

          expect(epics).to match_array([confidential_epic, public_epic])
        end
      end

      describe '.join_board_position' do
        it 'returns epics with joined position for the board' do
          positions = described_class.join_board_position(board.id)
            .select('boards_epic_board_positions.relative_position as pos').map(&:pos)

          # confidential_epic and public_epic should have both nil position for the board
          expect(positions).to match_array([20, 10, 20, nil, nil])
        end
      end
    end

    describe 'title sort scopes' do
      let_it_be(:epic1) { create(:epic, title: 'foo') }
      let_it_be(:epic2) { create(:epic, title: 'bar') }
      let_it_be(:epic3) { create(:epic, title: 'baz') }
      let_it_be(:epic4) { create(:epic, title: 'Baz 2') }

      describe '.order_title_asc' do
        it 'returns epics ordered by title, ascending' do
          expect(described_class.order_title_asc).to eq([epic2, epic3, epic4, epic1, confidential_epic, public_epic])
        end

        describe '.order_title_desc' do
          it 'returns epics ordered by title, decending' do
            expect(described_class.order_title_desc).to eq([public_epic, confidential_epic, epic1, epic4, epic3, epic2])
          end
        end
      end
    end

    describe '.in_milestone' do
      let_it_be(:milestone) { create(:milestone, project: project) }

      it 'returns epics which have an issue in the milestone' do
        epic1 = create(:epic, group: group)
        epic2 = create(:epic, group: group)
        epic3 = create(:epic, group: group)
        create(:issue, project: project, milestone: milestone, epic: epic1)
        create(:issue, project: project, milestone: milestone, epic: epic2)
        create(:issue, project: project, epic: epic3)

        expect(described_class.in_milestone(milestone.id)).to match_array([epic1, epic2])
      end

      context 'when sorted by title' do
        let_it_be(:epic_b) { create(:epic, group: group, title: 'B epic') }
        let_it_be(:epic_a) { create(:epic, group: group, title: 'a epic') }
        let_it_be(:epic_c) { create(:epic, group: group, title: 'C epic') }

        before_all do
          create_list(:issue, 2, project: project, milestone: milestone, epic: epic_b)
          create(:issue, project: project, milestone: milestone, epic: epic_a)
          create(:issue, project: project, epic: epic_c)
        end

        it 'returns each matching epic once in title order', :aggregate_failures do
          epics = described_class.in_milestone(milestone.id)

          expect(epics.sort_by_attribute('title_asc')).to eq([epic_a, epic_b])
          expect(epics.sort_by_attribute('title_desc')).to eq([epic_b, epic_a])
        end
      end
    end

    describe '.in_work_item_parents' do
      let_it_be(:parent_epic) { create(:epic, group: group) }

      context 'with child epics' do
        let_it_be(:child_epic1) { create(:epic, group: group, parent: parent_epic) }
        let_it_be(:child_epic2) { create(:epic, group: group, parent: parent_epic) }
        let_it_be(:other_epic) { create(:epic, group: group) }

        it 'returns epics that are children of the given work item' do
          result = described_class.in_work_item_parents(parent_epic.issue_id)

          expect(result).to match_array([child_epic1, child_epic2])
          expect(result).not_to include(other_epic)
        end
      end

      context 'when work item has no children' do
        it 'returns empty relation' do
          result = described_class.in_work_item_parents(parent_epic.issue_id)

          expect(result).to be_empty
        end
      end

      context 'with nested epic hierarchies' do
        let(:grandparent_epic) { create(:epic, group: group) }
        let(:parent_epic) { create(:epic, group: group, parent: grandparent_epic) }
        let(:child_epic) { create(:epic, group: group, parent: parent_epic) }

        it 'returns only direct children for each level' do
          grandparent_children = described_class.in_work_item_parents(grandparent_epic.issue_id)
          parent_children = described_class.in_work_item_parents(parent_epic.issue_id)

          expect(grandparent_children).to contain_exactly(parent_epic)
          expect(parent_children).to contain_exactly(child_epic)
        end
      end
    end

    describe 'from_id' do
      let_it_be(:max_id) { described_class.maximum(:id) }
      let_it_be(:epic1) { create(:epic, id: max_id + 1) }
      let_it_be(:epic2) { create(:epic, id: max_id + 2) }
      let_it_be(:epic3) { create(:epic, id: max_id + 3) }

      it 'returns records with id bigger or equal to the provided param' do
        expect(described_class.from_id(epic2.id)).to match_array([epic2, epic3])
      end
    end

    describe '.preload_group_and_routables' do
      before_all do
        create(:epic, group: group)
      end

      subject(:preload_group_and_routables) do
        described_class.in_selected_groups(group).preload_group_and_routables
      end

      it { expect(preload_group_and_routables.first.association(:group)).to be_loaded }
      it { expect(preload_group_and_routables.first.group.association(:route)).to be_loaded }
      it { expect(preload_group_and_routables.first.group.association(:saml_provider)).to be_loaded }
      it { expect(preload_group_and_routables.first.group.association(:ip_restrictions)).to be_loaded }
    end

    describe '.order_by_hierarchy_order' do
      let_it_be(:group) { create(:group) }
      let_it_be(:root_epic) { create(:epic, group: group) }
      let_it_be(:ancestor_epic) { create(:epic, group: group, parent: root_epic) }
      let_it_be(:parent_epic) { create(:epic, group: group, parent: ancestor_epic) }
      let_it_be(:child_epic) { create(:epic, group: group, parent: parent_epic) }
      let_it_be(:other_epic1) { create(:epic, group: group) }
      let_it_be(:other_epic2) { create(:epic, group: group) }

      it 'returns epics ordered by hierarchy position' do
        epics = described_class.where(id: [root_epic.id, ancestor_epic.id, parent_epic.id])
                               .order_by_hierarchy_order(child_epic)

        expect(epics).to eq([parent_epic, ancestor_epic, root_epic])
      end

      it 'includes the child epic if it is in the where clause' do
        epics = described_class.where(id: [root_epic.id, ancestor_epic.id, parent_epic.id, child_epic.id])
                               .order_by_hierarchy_order(child_epic)

        expect(epics.map(&:id)).to include(child_epic.id)
      end

      context 'when child epic has no ancestors' do
        it 'returns the original scope' do
          epics = described_class.where(id: other_epic1.id).order_by_hierarchy_order(other_epic1)

          expect(epics).to eq([other_epic1])
        end
      end

      context 'when ancestor_ids is blank' do
        it 'returns the original scope' do
          allow(other_epic1).to receive(:work_item_ancestors_ids).and_return([])
          epics = described_class.where(id: other_epic1.id).order_by_hierarchy_order(other_epic1)

          expect(epics).to eq([other_epic1])
        end
      end

      context 'when ancestor_ids has only one element' do
        it 'returns the original scope' do
          allow(parent_epic).to receive(:work_item_ancestors_ids).and_return([root_epic.issue_id])
          epics = described_class.where(id: parent_epic.id).order_by_hierarchy_order(parent_epic)

          expect(epics).to eq([parent_epic])
        end
      end

      context 'when hierarchy_order parameter is provided' do
        it 'returns epics ordered by hierarchy position ascending' do
          epics = described_class.where(id: [root_epic.id, ancestor_epic.id, parent_epic.id])
                                 .order_by_hierarchy_order(child_epic, hierarchy_order: :asc)

          expect(epics).to eq([parent_epic, ancestor_epic, root_epic])
        end

        it 'returns epics ordered by hierarchy position descending' do
          epics = described_class.where(id: [root_epic.id, ancestor_epic.id, parent_epic.id])
                                 .order_by_hierarchy_order(child_epic, hierarchy_order: :desc)

          expect(epics).to eq([root_epic, ancestor_epic, parent_epic])
        end

        it 'returns the original scope when child has no ancestors and hierarchy_order is provided' do
          epics = described_class.where(id: other_epic1.id)
                                 .order_by_hierarchy_order(other_epic1, hierarchy_order: :desc)

          expect(epics).to eq([other_epic1])
        end
      end
    end
  end

  describe 'ordering' do
    let_it_be(:epic1) { create(:epic, start_date: 7.days.ago, end_date: 3.days.ago, updated_at: 3.days.ago, created_at: 7.days.ago, relative_position: 3, title: 'foo') }
    let_it_be(:epic2) { create(:epic, start_date: 3.days.ago, updated_at: 10.days.ago, created_at: 12.days.ago, relative_position: 1, title: 'bar') }
    let_it_be(:epic3) { create(:epic, end_date: 5.days.ago, updated_at: 5.days.ago, created_at: 6.days.ago, relative_position: 2, title: 'baz') }
    let_it_be(:epic4) { create(:epic, relative_position: 4, title: 'world') }

    def epics(order_by)
      described_class.order_by(order_by)
    end

    it 'orders by start_or_end_date' do
      expect(epics(:start_or_end_date)).to eq([epic4, epic1, epic3, epic2])
    end

    it 'orders by start_date ASC' do
      expect(epics(:start_date_asc)).to eq([epic1, epic2, epic4, epic3])
    end

    it 'orders by start_date DESC' do
      expect(epics(:start_date_desc)).to eq([epic2, epic1, epic4, epic3])
    end

    it 'orders by end_date ASC' do
      expect(epics(:end_date_asc)).to eq([epic3, epic1, epic4, epic2])
    end

    it 'orders by end_date DESC' do
      expect(epics(:end_date_desc)).to eq([epic1, epic3, epic4, epic2])
    end

    it 'orders by updated_at ASC' do
      expect(epics(:updated_asc)).to eq([epic2, epic3, epic1, epic4])
    end

    it 'orders by updated_at DESC' do
      expect(epics(:updated_desc)).to eq([epic4, epic1, epic3, epic2])
    end

    it 'orders by created_at ASC' do
      expect(epics(:created_asc)).to eq([epic2, epic1, epic3, epic4])
    end

    it 'orders by created_at DESC' do
      expect(epics(:created_desc)).to eq([epic4, epic3, epic1, epic2])
    end

    it 'orders by relative_position ASC' do
      expect(epics(:relative_position)).to eq([epic2, epic3, epic1, epic4])
    end

    it 'orders by title ASC' do
      expect(epics(:title_asc)).to eq([epic2, epic3, epic1, epic4])
    end

    it 'orders by title DESC' do
      expect(epics(:title_desc)).to eq([epic4, epic1, epic3, epic2])
    end
  end

  context 'order by closed_at' do
    let_it_be(:epic_a) { create(:epic, closed_at: 1.day.ago) }
    let_it_be(:epic_b) { create(:epic, closed_at: 5.days.ago) }
    let_it_be(:epic_c_nil) { create(:epic, closed_at: nil) }
    let_it_be(:epic_d) { create(:epic, closed_at: 3.days.ago) }

    describe '.order_closed_at_asc' do
      it 'orders on closed at' do
        expect(described_class.order_closed_at_asc.to_a).to eq([epic_b, epic_d, epic_a, epic_c_nil])
      end
    end

    describe '.order_closed_at_desc' do
      it 'orders on closed at' do
        expect(described_class.order_closed_at_desc.to_a).to eq([epic_a, epic_d, epic_b, epic_c_nil])
      end
    end
  end
end
