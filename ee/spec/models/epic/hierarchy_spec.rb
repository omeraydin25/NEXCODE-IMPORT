# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from epic_spec.rb by topic
  include NestedEpicsHelper
  include LegacyEpicsHelper

  let_it_be(:group) { create(:group) }
  let_it_be(:descendant_group) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: group) }

  describe '#valid_parent?' do
    context 'basic checks' do
      let(:epic) { build(:epic, group: group) }

      it 'returns true without parent' do
        expect(epic.valid_parent?).to be_truthy
      end

      it 'returns true with a valid parent' do
        epic.parent = create(:epic, group: group)

        expect(epic.valid_parent?).to be_truthy
      end

      it 'returns false when level is too deep' do
        epic1 = create(:epic, group: group)
        add_parents_to(epic: epic1, count: 6)

        epic.parent = epic1
        epic1.reload
        expect(epic.valid_parent?).to be_falsey
      end

      context 'with parent in a descendant group' do
        let_it_be(:parent_epic) { create(:epic, group: descendant_group) }

        it 'returns true' do
          epic.parent = parent_epic

          expect(epic.valid_parent?).to be_truthy
        end
      end

      context 'with parent from a different group hierarchy' do
        let_it_be(:other_group) { create(:group) }
        let_it_be(:other_epic) { create(:epic, group: other_group) }

        it 'returns true' do
          epic.parent = other_epic

          expect(epic.valid_parent?).to be_truthy
        end
      end
    end

    context 'when adding an Epic that has existing children' do
      let_it_be(:parent_epic) { create(:epic, group: group) }

      let(:epic) { build(:epic, group: group) }

      it 'returns true when total depth after adding will not exceed limit' do
        create(:epic, group: group, parent: epic)

        epic.parent = parent_epic

        expect(epic.valid_parent?).to be_truthy
      end

      it 'returns false when total depth after adding would exceed limit' do
        add_children_to(epic: epic, count: 6)

        epic.parent = parent_epic

        expect(epic.valid_parent?).to be_falsey
      end
    end

    context 'when parent has ancestors and epic has children' do
      let_it_be_with_refind(:root_epic) { create(:epic, group: group) }
      let_it_be(:parent_epic) { create(:epic, group: group, parent: root_epic) }

      let(:epic) { build(:epic, group: group) }
      let(:child_epic1) { create(:epic, group: group, parent: epic) }

      it 'returns true when total depth after adding will not exceed limit' do
        epic.parent = parent_epic

        expect(epic.valid_parent?).to be_truthy
      end

      it 'returns false when total depth after adding would exceed limit' do
        add_parents_to(epic: root_epic, count: 2)
        add_children_to(epic: child_epic1, count: 2)

        epic.work_item_parent_link = build(:parent_link, work_item_parent: parent_epic.work_item, work_item: epic.work_item)
        epic.parent = parent_epic
        parent_epic.reload

        expect(epic.valid_parent?).to be_falsey
      end
    end

    context 'when hierarchy is cyclic' do
      let(:epic) { create(:epic, group: group) }

      it 'returns false when parent is same as the epic' do
        epic.parent = epic

        expect(epic.valid_parent?).to be_falsey
      end

      it 'returns false when child epic is parent of the given parent' do
        epic1 = create(:epic, group: group, parent: epic)
        epic.parent = epic1
        epic1.reload
        expect(epic.valid_parent?).to be_falsey
      end

      it 'returns false when child epic is an ancestor of the given parent' do
        epic1 = create(:epic, group: group, parent: epic)
        epic2 = create(:epic, group: group, parent: epic1)
        epic.parent = epic2
        epic2.reload
        expect(epic.valid_parent?).to be_falsey
      end
    end
  end

  context 'hierarchy' do
    # Epic and work item ids come from separate sequences that start at 1, so they can coincide.
    # Negative epic ids can never equal a work item id, so the examples can tell the two apart.
    let_it_be_with_reload(:epic1) { create(:epic, id: -1, group: group) }
    let_it_be_with_reload(:epic2) { create(:epic, id: -2, group: group, parent: epic1) }
    let_it_be_with_reload(:epic3) { create(:epic, id: -3, group: group, parent: epic2) }
    let_it_be_with_reload(:epic4) { create(:epic, id: -4, group: group, parent: epic3) }

    describe '#work_item_ancestors' do
      it 'returns all ancestors for an epic ordered correctly' do
        expect(epic4.work_item_ancestors).to match_array([epic3, epic2, epic1])
      end

      it 'returns an empty array if an epic does not have any parent' do
        expect(epic1.work_item_ancestors).to be_empty
      end
    end

    describe '#work_item_ancestors_ids_with_order' do
      it 'returns all ancestor IDs in ascending order by default' do
        ancestor_ids = epic4.work_item_ancestors_ids_with_order

        expect(ancestor_ids).to eq([epic3.issue_id, epic2.issue_id, epic1.issue_id])
      end

      it 'returns all ancestor IDs in ascending order when explicitly specified' do
        ancestor_ids = epic4.work_item_ancestors_ids_with_order(hierarchy_order: :asc)

        expect(ancestor_ids).to eq([epic3.issue_id, epic2.issue_id, epic1.issue_id])
      end

      it 'returns all ancestor IDs in descending order' do
        ancestor_ids = epic4.work_item_ancestors_ids_with_order(hierarchy_order: :desc)

        expect(ancestor_ids).to eq([epic1.issue_id, epic2.issue_id, epic3.issue_id])
      end

      it 'returns an empty array if an epic does not have any parent' do
        expect(epic1.work_item_ancestors_ids_with_order).to be_empty
      end

      it 'returns work item IDs, not epic IDs' do
        ancestor_ids = epic4.work_item_ancestors_ids_with_order

        expect(ancestor_ids).to all(be_a(Integer))
        expect(ancestor_ids).not_to include(epic3.id, epic2.id, epic1.id)
        expect(ancestor_ids).to include(epic3.issue_id, epic2.issue_id, epic1.issue_id)
      end

      context 'with different hierarchy depths' do
        it 'returns correct order for shallow hierarchy' do
          ancestor_ids = epic2.work_item_ancestors_ids_with_order

          expect(ancestor_ids).to eq([epic1.issue_id])
        end
      end
    end
  end

  describe '.deepest_relationship_level' do
    context 'when there are no epics' do
      it 'returns nil' do
        expect(described_class.deepest_relationship_level).to be_nil
      end
    end

    it 'returns the deepest relationship level between epics' do
      group_1 = create(:group)
      group_2 = create(:group)

      # No relationship
      create(:epic, group: group_1)

      # Two levels relationship
      group_1_epic_1 = create(:epic, group: group_1)
      create(:epic, group: group_1, parent: group_1_epic_1)

      # Three levels relationship
      group_2_epic_1 = create(:epic, group: group_2)
      group_2_epic_2 = create(:epic, group: group_2, parent: group_2_epic_1)
      create(:epic, group: group_2, parent: group_2_epic_2)

      expect(described_class.deepest_relationship_level).to eq(3)
    end
  end

  describe '#has_children?' do
    let_it_be_with_reload(:epic) { create(:epic, group: group) }

    it 'has no children' do
      expect(epic.has_children?).to be_falsey
    end

    it 'has child epics' do
      create(:epic, group: group, parent: epic)

      expect(epic.reload.has_children?).to be_truthy
    end
  end

  describe '#children' do
    let_it_be_with_reload(:epic) { create(:epic, group: group) }

    it 'returns empty relation when epic has no children' do
      expect(epic.children).to be_empty
    end

    it 'returns direct child epics' do
      child1 = create(:epic, group: group, parent: epic)
      child2 = create(:epic, group: group, parent: epic)
      child3 = create(:epic, group: group, parent: epic)

      children = epic.reload.children

      expect(children).to match_array([child1, child2, child3])
    end

    it 'does not include grandchildren epics' do
      child = create(:epic, group: group, parent: epic)
      grandchild = create(:epic, group: group, parent: child)

      children = epic.reload.children

      expect(children).to contain_exactly(child)
      expect(children).not_to include(grandchild)
    end

    it 'returns only epics, not issues' do
      child_epic = create(:epic, group: group, parent: epic)
      issue = create(:issue, project: project)
      create(:epic_issue, epic: epic, issue: issue)

      children = epic.reload.children

      expect(children).to contain_exactly(child_epic)
    end

    it 'returns correct children after parent reassignment' do
      original_parent = create(:epic, group: group)
      new_parent = create(:epic, group: group)
      child = create(:epic, group: group, parent: original_parent)

      expect(original_parent.reload.children).to include(child)
      expect(new_parent.reload.children).not_to include(child)

      child.work_item_parent_link.update!(work_item_parent: new_parent.work_item)
      child.update!(parent: new_parent)

      expect(original_parent.reload.children).not_to include(child)
      expect(new_parent.reload.children).to include(child)
    end

    it 'handles multiple children updates correctly' do
      child1 = create(:epic, group: group, parent: epic)
      child2 = create(:epic, group: group, parent: epic)

      expect(epic.reload.children.count).to eq(2)

      child1.destroy!

      expect(epic.reload.children).to contain_exactly(child2)
    end

    it 'returns children from same group' do
      child = create(:epic, group: group, parent: epic)

      expect(epic.reload.children).to include(child)
    end

    it 'returns children from descendant groups' do
      child = create(:epic, group: descendant_group, parent: epic)

      expect(epic.reload.children).to include(child)
    end
  end

  describe '#has_issues?' do
    let_it_be_with_reload(:epic) { create(:epic, group: group) }

    it 'has no issues' do
      expect(epic.has_issues?).to be_falsey
    end

    it 'has child issues' do
      create(:epic_issue, epic: epic, issue: create(:issue, project: project))

      expect(epic.has_issues?).to be_truthy
    end
  end

  describe '#has_parent?' do
    let_it_be_with_reload(:epic) { create(:epic, group: group) }

    it 'has no parent' do
      expect(epic.has_parent?).to be_falsey
    end

    it 'has parent' do
      parent_epic = create(:epic, group: group)

      epic.parent_id = parent_epic.id
      expect(epic.has_parent?).to be_truthy
    end
  end

  context 'with existing epics and related issues' do
    let_it_be(:epic1) { create(:epic, group: group) }
    let_it_be(:epic2) { create(:epic, group: group, parent: epic1) }
    let_it_be(:epic3) { create(:epic, group: group, parent: epic2, state: :closed) }
    let_it_be(:epic4) { create(:epic, group: group) }
    let_it_be(:issue1) { create(:issue, weight: 2, project: project) }
    let_it_be(:issue2) { create(:issue, weight: 3, project: project) }
    let_it_be(:issue3) { create(:issue, state: :closed, project: project) }
    let_it_be(:epic_issue1) { create(:epic_issue, epic: epic2, issue: issue1, relative_position: 5) }
    let_it_be(:epic_issue2) { create(:epic_issue, epic: epic2, issue: issue2, relative_position: 2) }
    let_it_be(:epic_issue3) { create(:epic_issue, epic: epic3, issue: issue3) }

    describe '.related_issues' do
      it 'returns epic issues ordered by relative position' do
        result = described_class.related_issues(ids: [epic1.id, epic2.id])

        expect(result.pluck(:id)).to eq [issue2.id, issue1.id]
      end
    end

    describe '.ids_for_base_and_decendants' do
      it 'returns epic ids only for selected epics or its descendant epics' do
        create(:epic, group: group)

        expect(described_class.ids_for_base_and_decendants([epic1.id, epic4.id]))
          .to match_array([epic1.id, epic2.id, epic3.id, epic4.id])
      end
    end

    describe '.issue_metadata_for_epics' do
      it 'returns hash containing epic issues count and weight and epic status' do
        result = described_class.issue_metadata_for_epics(epic_ids: [epic2.id, epic3.id], limit: 100)

        expected = [{
          "epic_state_id" => 1,
          "id" => epic2.id,
          "iid" => epic2.iid,
          "issues_count" => 2,
          "issues_state_id" => 1,
          "issues_weight_sum" => 5,
          "parent_id" => epic1.id,
          "start_date" => epic2.start_date,
          "end_date" => epic2.end_date
        }, {
          "epic_state_id" => 2,
          "id" => epic3.id,
          "iid" => epic3.iid,
          "issues_count" => 1,
          "issues_state_id" => 2,
          "issues_weight_sum" => 0,
          "parent_id" => epic2.id,
          "start_date" => epic3.start_date,
          "end_date" => epic3.end_date
        }]
        expect(result).to match_array(expected)
      end

      context 'with multiple health statuses' do
        let_it_be(:issue4) { create(:issue, :opened, :on_track, project: project) }
        let_it_be(:issue5) { create(:issue, :opened, :needs_attention, project: project) }
        let_it_be(:issue6) { create(:issue, :opened, :at_risk, project: project) }
        let_it_be(:issue7) { create(:issue, :opened, :at_risk, project: project) }

        before do
          # Connect issues to epic 2
          create(:epic_issue, epic: epic2, issue: issue4)
          create(:epic_issue, epic: epic2, issue: issue5)
          create(:epic_issue, epic: epic2, issue: issue6)
          # Connect issues to epic 3
          create(:epic_issue, epic: epic3, issue: issue7)
        end

        it 'returns hash containing epic issues count, weight, epic status and epic issues health statuses' do
          result = described_class.issue_metadata_for_epics(epic_ids: [epic2.id, epic3.id], limit: 100, count_health_status: true)

          expected = [{
            "epic_state_id" => 1,
            "id" => epic2.id,
            "iid" => epic2.iid,
            "issues_count" => 5,
            "issues_state_id" => 1,
            "issues_weight_sum" => 5,
            "parent_id" => epic1.id,
            "issues_on_track" => 1,
            "issues_needs_attention" => 1,
            "issues_at_risk" => 1,
            "start_date" => epic2.start_date,
            "end_date" => epic2.end_date
          }, {
            "epic_state_id" => 2,
            "id" => epic3.id,
            "iid" => epic3.iid,
            "issues_count" => 1,
            "issues_state_id" => 2,
            "issues_weight_sum" => 0,
            "parent_id" => epic2.id,
            "issues_on_track" => 0,
            "issues_needs_attention" => 0,
            "issues_at_risk" => 0,
            "start_date" => epic3.start_date,
            "end_date" => epic3.end_date
          }, {
            "epic_state_id" => 2,
            "id" => epic3.id,
            "iid" => epic3.iid,
            "issues_count" => 1,
            "issues_state_id" => 1,
            "issues_weight_sum" => 0,
            "parent_id" => epic2.id,
            "issues_on_track" => 0,
            "issues_needs_attention" => 0,
            "issues_at_risk" => 1,
            "start_date" => epic3.start_date,
            "end_date" => epic3.end_date
          }]

          expect(result).to match_array(expected)
        end
      end
    end
  end

  describe '#total_issue_weight_and_count' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:epic) { create(:epic, group: group) }
    let_it_be(:issue) { create(:issue, weight: 20, project: project) }
    let_it_be(:issue2) { create(:issue, :closed, weight: 30, project: project) }
    let_it_be(:epic_issue) { create(:epic_issue, epic: epic, issue: issue) }
    let_it_be(:epic_issue2) { create(:epic_issue, epic: epic, issue: issue2) }

    let_it_be(:subepic) do
      create(
        :epic, parent: epic, group: group, total_opened_issue_weight: 10,
        total_closed_issue_weight: 20, total_opened_issue_count: 2,
        total_closed_issue_count: 3
      )
    end

    it 'returns hash of total issue weight and count including its subepics' do
      expect(epic.total_issue_weight_and_count).to eq(
        {
          total_opened_issue_weight: 30,
          total_closed_issue_weight: 50,
          total_opened_issue_count: 3,
          total_closed_issue_count: 4
        }
      )
    end
  end

  describe '#update_cached_metadata' do
    let_it_be(:parent_epic) { create(:epic, group: group) }

    it 'schedules cache update for parent epic when new subepic is created' do
      expect(::Epics::UpdateCachedMetadataWorker).to receive(:perform_async).with([parent_epic.id]).once

      create(:epic, parent: parent_epic, group: group)
    end

    it 'skips cache update if there is no epic parent' do
      expect(::Epics::UpdateCachedMetadataWorker).not_to receive(:perform_async)

      create(:epic, group: group)
    end

    context 'when adding existing subepic' do
      let_it_be_with_refind(:subepic) { create(:epic, group: group) }

      it 'schedules cache update for parent epic' do
        expect(::Epics::UpdateCachedMetadataWorker).to receive(:perform_async).with([parent_epic.id]).once

        subepic.work_item_parent_link = build(:parent_link, work_item_parent: parent_epic.work_item, work_item: subepic.work_item)
        subepic.update!(parent: parent_epic)
      end
    end

    context 'when epic is already assigned to other epic' do
      let_it_be(:old_parent) { create(:epic, group: group) }
      let_it_be_with_refind(:subepic) { create(:epic, group: group, parent: old_parent) }

      it 'schedules cache update for old parent and new parent epics' do
        expect(::Epics::UpdateCachedMetadataWorker).to receive(:perform_async).with([parent_epic.id]).once
        expect(::Epics::UpdateCachedMetadataWorker).to receive(:perform_async).with([old_parent.id]).once

        assign_epic_parent(subepic, parent_epic)
      end

      it 'schedules cache update for parent epic when removing subepic parent' do
        expect(::Epics::UpdateCachedMetadataWorker).to receive(:perform_async).with([old_parent.id]).once

        subepic.update!(parent: nil)
      end

      it 'schedules cache update for parent epic when subepic is destroyed' do
        expect(::Epics::UpdateCachedMetadataWorker).to receive(:perform_async).with([old_parent.id]).once

        subepic.destroy!
      end
    end
  end
end
