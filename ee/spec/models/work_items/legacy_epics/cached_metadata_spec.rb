# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::LegacyEpics::CachedMetadata, feature_category: :portfolio_management do
  describe '.parent_epic_ids_outside' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:group) { create(:group, parent: root_group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:root_epic) { create(:epic, group: root_group) }
    let_it_be(:unrelated_epic) { create(:epic, group: root_group) }
    let_it_be(:epic) { create(:epic, group: group) }
    let_it_be(:subepic1) { create(:epic, parent: root_epic, group: subgroup) }
    let_it_be(:subepic2) { create(:epic, parent: epic, group: subgroup) }
    let_it_be(:subepic3) { create(:epic, parent: subepic1, group: subgroup) }

    it 'returns parent ids of epics of the given group that belongs to ancestor groups' do
      stub_const("#{described_class}::EPIC_BATCH_SIZE", 1)

      expect(described_class.parent_epic_ids_outside(subgroup)).to match_array([epic.id, root_epic.id])
    end
  end

  describe '.epic_ids_for_project_issues' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:project) { create(:project, group: subgroup) }
    let_it_be(:issue1) { create(:issue, project: project) }
    let_it_be(:issue2) { create(:issue, project: project) }
    let_it_be(:epic1) { create(:epic, group: group) }
    let_it_be(:epic2) { create(:epic, group: subgroup) }
    let_it_be(:unrelated_epic) { create(:epic, group: subgroup) }
    let_it_be(:epic_issue1) { create(:epic_issue, epic: epic1, issue: issue1) }
    let_it_be(:epic_issue2) { create(:epic_issue, epic: epic2, issue: issue2) }

    it 'returns epic ids referenced by issues in this project' do
      stub_const("#{described_class}::ISSUE_BATCH_SIZE", 1)

      expect(described_class.epic_ids_for_project_issues(project)).to match_array([epic1.id, epic2.id])
    end
  end
end
