# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Epic work item detail', :js, feature_category: :team_planning do
  include DragTo
  include ListboxHelpers

  let_it_be_with_refind(:user) { create(:user) }

  let_it_be(:group) { create(:group, :nested, developers: user) }
  let_it_be(:label) { create(:group_label, group: group) }
  let_it_be(:label2) { create(:group_label, group: group) }
  let_it_be_with_reload(:work_item) do
    create(:work_item, :epic_with_legacy_epic, :group_level, namespace: group, labels: [label])
  end

  let(:work_items_path) { group_epic_path(group, work_item.iid) }

  context 'for signed in user' do
    let(:child_item) { create(:work_item, :epic_with_legacy_epic, namespace: group) }
    let(:linked_item) { child_item }

    before do
      stub_licensed_features(epic_colors: true, epics: true, linked_items_epics: true,
        related_epics: true, subepics: true)
      page.current_window.resize_to(1200, 2400)
      sign_in(user)
      visit work_items_path

      # The child items card mounts after the linked items card and pushes it down by one card,
      # which is the exact gap between their "Add" buttons, so a click aimed at the linked items
      # card before the shift reaches the child items card instead.
      find_by_testid('work-item-tree')
      find_by_testid('work-item-relationships')
    end

    # Title, todos, confidentiality and notifications on an epic are covered in epic_boards_sidebar_spec.rb.
    # Health status and time tracking are covered in work_item_detail_spec.rb and okr_spec.rb.
    it_behaves_like 'work items hierarchy', 'work-item-tree', :epic
    it_behaves_like 'work items linked items blocking relationships'
    it_behaves_like 'work items toggle status button'
    it_behaves_like 'work items assignees'
    it_behaves_like 'work items labels', 'group'
    it_behaves_like 'work items rolled up dates'
  end

  context 'without epics license' do
    before do
      stub_licensed_features(epics: false)
      sign_in(user)
      visit work_items_path
    end

    it 'shows 404' do
      expect(page).to have_content 'Page not found'
    end
  end
end
