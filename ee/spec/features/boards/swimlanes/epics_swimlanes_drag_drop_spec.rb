# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'epics swimlanes', :js, feature_category: :planning_views do
  include MobileHelpers
  include BoardHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :public, maintainers: user) }
  let_it_be(:project) { create(:project, :public, group: group, maintainers: user) }

  let_it_be(:board) { create(:board, project: project) }
  let_it_be(:label) { create(:label, project: project, name: 'Label 1') }
  let_it_be(:list) { create(:list, board: board, label: label, position: 0) }

  let_it_be(:issue1) { create(:issue, project: project, labels: [label]) }

  let_it_be(:epic1) { create(:epic, group: group, title: 'Beta') }
  let_it_be(:epic2) { create(:epic, group: group, title: 'Alpha') }

  let(:board_path) { project_boards_path(project) }

  before do
    stub_licensed_features(epics: true, swimlanes: true)

    sign_in(user)
    load_board board_path
    load_epic_swimlanes
    load_unassigned_issues
  end

  context 'when no epic is displayed' do
    it('user can drag and drop between columns') do
      wait_for_board_cards_in_unassigned_lane(1, 1)

      epic_lanes = page.all(:css, '.board-epic-lane')
      expect(epic_lanes.length).to eq(0)

      drag(list_from_index: 1, list_to_index: 0)
      wait_for_board_cards_in_unassigned_lane(0, 1)
    end
  end

  context 'when dragging and dropping issue' do
    let_it_be(:issue2) { create(:issue, project: project) }
    let_it_be(:issue3) { create(:issue, project: project, state: :closed) }
    let_it_be(:issue4) { create(:issue, project: project) }

    let_it_be(:epic_issue1) { create(:epic_issue, epic: epic1, issue: issue1) }
    let_it_be(:epic_issue2) { create(:epic_issue, epic: epic2, issue: issue2) }
    let_it_be(:epic_issue3) { create(:epic_issue, epic: epic2, issue: issue3) }

    before do
      # TODO: remove threshold after epic-work item sync
      # issue: https://gitlab.com/gitlab-org/gitlab/-/issues/438295
      allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(155)
    end

    it 'between epics' do
      wait_for_board_cards(1, 2)
      wait_for_board_cards_in_first_epic(0, 1)
      wait_for_board_cards_in_second_epic(1, 1)

      epic_lanes = page.all(:css, '.board-epic-lane')
      expect(epic_lanes.length).to eq(2)

      drag(list_from_index: 4, list_to_index: 1)

      epic_lanes = page.all(:css, '.board-epic-lane')
      expect(epic_lanes.length).to eq(1)

      wait_for_board_cards_in_first_epic(1, 1)
    end

    it 'from epic to unassigned issues lane' do
      wait_for_board_cards(1, 2)
      wait_for_board_cards_in_second_epic(1, 1)

      epic_lanes = page.all(:css, '.board-epic-lane')
      expect(epic_lanes.length).to eq(2)

      drag(list_from_index: 4, list_to_index: 7)

      epic_lanes = page.all(:css, '.board-epic-lane')
      expect(epic_lanes.length).to eq(1)

      wait_for_board_cards_in_unassigned_lane(1, 1)
    end

    it 'from unassigned issues lane to epic' do
      wait_for_board_cards(1, 2)
      wait_for_board_cards_in_unassigned_lane(0, 1)

      drag(list_from_index: 6, list_to_index: 3)

      wait_for_board_cards_in_second_epic(0, 1)

      within_testid('board-lane-unassigned-issues') do
        page.within(all(".board")[0]) do
          expect(page).to have_css('.board-card', count: 0)
        end
      end
    end

    it 'between lists within epic lane' do
      wait_for_board_cards(1, 2)
      wait_for_board_cards_in_first_epic(0, 1)

      drag(list_from_index: 0, list_to_index: 1)

      wait_for_board_cards(1, 1)
      wait_for_board_cards(2, 2)
      wait_for_board_cards_in_first_epic(0, 0)

      page.within(all("[data-testid='board-epic-lane-issues']")[0]) do
        page.within(all(".board")[1]) do
          expect(page).to have_css('.board-card', count: 1)
        end
      end
    end

    it 'between lists within unassigned lane' do
      wait_for_board_cards(1, 2)
      wait_for_board_cards_in_second_epic(1, 1)
      wait_for_board_cards_in_unassigned_lane(0, 1)

      drag(list_from_index: 6, list_to_index: 7)

      wait_for_board_cards(1, 1)
      wait_for_board_cards(2, 2)
      wait_for_board_cards_in_unassigned_lane(0, 0)

      within_testid('board-lane-unassigned-issues') do
        page.within(all(".board")[1]) do
          expect(page).to have_css('.board-card', count: 1)
        end
      end
    end

    it 'between lists and epics' do
      inspect_requests(inject_headers: { 'X-GITLAB-DISABLE-SQL-QUERY-LIMIT' => 'https://gitlab.com/gitlab-org/gitlab/-/issues/323426' }) do
        wait_for_board_cards(1, 2)
        wait_for_board_cards_in_second_epic(1, 1)

        drag(list_from_index: 4, list_to_index: 2)

        wait_for_board_cards(2, 0)
        wait_for_board_cards(3, 2)

        page.within(all("[data-testid='board-epic-lane-issues']")[0]) do
          page.within(all(".board")[2]) do
            expect(page).to have_css('.board-card', count: 2)
          end
        end
      end
    end
  end

  context 'when issues from different projects share an iid on a group board' do
    let_it_be(:other_project) { create(:project, :public, group: group) }
    let_it_be(:other_issue) { create(:issue, project: other_project, iid: issue1.iid) }
    let_it_be(:group_board) { create(:board, group: group) }
    let_it_be(:group_label) { create(:group_label, group: group, name: 'Doing') }
    let_it_be(:group_list) { create(:list, board: group_board, label: group_label, position: 0) }

    let(:board_path) { group_board_path(group, group_board) }

    it 'moves and relabels the dragged issue only' do
      resize_window(2000, 1200)

      within_testid('board-lane-unassigned-issues') do
        cards = all('.board')[0].all('.board-card', count: 2)
        expect(cards.first).to have_content(issue1.title)
        expect(cards.last).to have_content(other_issue.title)

        doing_cell = find(".board-cell[data-list-id='gid://gitlab/List/#{group_list.id}']")
        cards.last.drag_to(doing_cell)

        page.within(doing_cell) do
          expect(page).to have_css('.board-card', count: 1)
          expect(page).to have_content(other_issue.title)
        end
      end

      # The card moves on the optimistic response, so wait for the server write.
      wait_for('dragged issue to be relabelled', polling_interval: 0.1) do
        other_issue.reload.labels.include?(group_label)
      end

      expect(other_issue.reload.labels).to contain_exactly(group_label)
      expect(issue1.reload.labels).to contain_exactly(label)
    end
  end

  context 'when dragging and dropping list' do
    let_it_be(:label2) { create(:label, project: project, name: 'Label 2') }
    let_it_be(:list2) { create(:list, board: board, label: label2, position: 1) }

    it 're-orders lists' do
      headers = all('.board-header')
      from_header = headers.at(1)
      to_header = headers.at(2)
      from_header.drag_to(to_header)

      wait_for_requests

      expect(find_board_list_header(2)).to have_content(label2.title)
      expect(find_board_list_header(3)).to have_content(label.title)
      expect(list.reload.position).to eq(1)
      expect(list2.reload.position).to eq(0)
    end
  end

  def find_board_list_header(list_idx)
    find(".board:nth-child(#{list_idx}) [data-testid=\"board-list-header\"]")
  end

  def drag(selector: '.board-cell', list_from_index: 0, list_to_index: 0)
    # ensure there is enough horizontal space for four boards
    resize_window(2000, 1200)

    cells = all(selector)
    from_item = cells.at(list_from_index).find('.board-card')
    to_item = cells.at(list_to_index)
    from_item.drag_to(to_item)
  end

  def wait_for_board_cards(board_number, expected_cards)
    page.within(find(".board-swimlanes-headers .board:nth-child(#{board_number})")) do
      expect(page.find('.board-header')).to have_content(expected_cards.to_s)
    end
  end

  def wait_for_board_cards_in_first_epic(board_number, expected_cards)
    page.within(all("[data-testid='board-epic-lane-issues']")[0]) do
      page.within(all(".board")[board_number]) do
        expect(page).to have_css('.board-card', count: expected_cards)
      end
    end
  end

  def wait_for_board_cards_in_second_epic(board_number, expected_cards)
    page.within(all("[data-testid='board-epic-lane-issues']")[1]) do
      page.within(all(".board")[board_number]) do
        expect(page).to have_css('.board-card', count: expected_cards)
      end
    end
  end

  def wait_for_board_cards_in_unassigned_lane(board_number, expected_cards)
    within_testid('board-lane-unassigned-issues') do
      page.within(all(".board")[board_number]) do
        expect(page).to have_css('.board-card', count: expected_cards)
      end
    end
  end
end
