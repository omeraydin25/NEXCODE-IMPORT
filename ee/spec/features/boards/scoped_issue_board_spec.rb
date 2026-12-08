# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Scoped issue boards', :js, feature_category: :planning_views do
  include MobileHelpers
  include ListboxHelpers

  let_it_be(:user, freeze: false) { create(:user) }
  let_it_be(:group) { create(:group, :public, :crm_disabled) }
  let_it_be(:project, freeze: false) { create(:project, :public, namespace: group) }
  let_it_be(:project_2) { create(:project, :public, namespace: group) }
  let_it_be(:project_label) { create(:label, project: project, name: 'Planning') }
  let_it_be(:group_label) { create(:group_label, group: group, name: 'Group Label') }
  let_it_be(:milestone) { create(:milestone, project: project) }
  let_it_be(:board) { create(:board, project: project, name: 'Project board') }
  let_it_be(:group_board) { create(:board, group: group, name: 'Group board') }
  let_it_be(:filtered_board) { create(:board, project: project_2, name: 'Filtered board', milestone: milestone, assignee: user, weight: 2) }
  let_it_be(:issue) { create(:issue, project: project) }
  let_it_be(:issue_milestone) { create(:closed_issue, project: project, milestone: milestone) }
  let_it_be(:assigned_issue, freeze: false) { create(:issue, project: project, assignees: [user]) }

  let(:edit_board) { find_by_testid('boards-config-button') }
  let(:view_scope) { find_by_testid('boards-config-button') }
  let(:board_title) { find('.boards-selector-wrapper .gl-new-dropdown-toggle') }
  let(:filtered_search) { find_by_testid('issue-board-filtered-search') }
  let(:filter_input) { find('.gl-filtered-search-last-item') }
  let(:filter_first_suggestion) { find('.gl-filtered-search-suggestion-list').first('.gl-filtered-search-suggestion') }
  let(:filter_submit) { find('.gl-search-box-by-click-search-button') }

  before do
    stub_licensed_features(scoped_issue_board: true)
  end

  context 'when user has edit permissions' do
    before do
      group.add_maintainer(user)

      sign_in(user)

      # ensure there is enough vertical space for create/edit board modal
      resize_window(1920, 1080)
      visit project_boards_path(project)
      wait_for_requests

      # TODO: remove threshold once https://gitlab.com/gitlab-org/gitlab/-/issues/512056 is resolved
      # Incidents:
      # - https://gitlab.com/gitlab-org/quality/engineering-productivity/master-broken-incidents/-/issues/11282
      # - https://gitlab.com/gitlab-org/quality/engineering-productivity/master-broken-incidents/-/issues/11441
      allow(Gitlab::QueryLimiting::Transaction).to receive(:threshold).and_return(110)
    end

    after do
      restore_window_size
    end

    context 'when creating new board' do
      context 'with milestone' do
        it 'creates board filtering by milestone' do
          create_board_milestone(milestone.title)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, milestone.title)
          expect(page).to have_css('.board-card', count: 1)
        end

        it 'creates board filtering by No milestone' do
          create_board_milestone('No milestone')

          expect(find('.gl-filtered-search-scrollable')).to have_content("")
          expect(page).to have_css('.board-card', count: 2)
        end

        it 'creates board not filtering by Milestone' do
          create_board_milestone('Don\'t filter milestone')

          expect(find('.gl-filtered-search-scrollable')).to have_content("")
          expect(page).to have_css('.board-card', count: 3)
        end

        it 'creates board filtering by Any Milestone' do
          create_board_milestone('Any Milestone')

          expect(find('.gl-filtered-search-scrollable')).to have_content("")
          expect(page).to have_css('.board-card', count: 1)
        end

        context 'with iteration' do
          let_it_be(:cadence) { create(:iterations_cadence, group: group, active: true, duration_in_weeks: 1, title: 'one week iterations') }
          let_it_be(:iteration) { create(:current_iteration, :skip_future_date_validation, iterations_cadence: cadence, title: 'one test', group: group, start_date: 1.day.ago, due_date: Date.today) }

          it 'creates a board with any iteration within cadence' do
            create_board_iteration('Any')

            expect(find('.gl-filtered-search-scrollable')).to have_content(cadence.title)
            expect(find('.gl-filtered-search-scrollable')).to have_content('Any')

            expect(board_column(1)).to have_css('.board-card', count: 0)
          end
        end
      end

      context 'with labels' do
        let!(:label_1) { create(:label, project: project, name: 'Label 1') }
        let!(:label_2) { create(:label, project: project, name: 'Label 2') }
        let!(:issue) { create(:labeled_issue, project: project, labels: [label_1]) }
        let!(:issue_2) { create(:labeled_issue, project: project, labels: [label_2]) }
        let!(:issue_3) { create(:labeled_issue, project: project, labels: [label_1, label_2]) }

        it 'creates board filtering by one label' do
          create_board_label(label_1.title)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, label_1.title)
          expect(page).to have_css('.board-card', count: 2)
        end

        it 'creates board filtering by multiple labels' do
          create_board_label([label_1.title, label_2.title])

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, label_1.title)
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, label_2.title)
          expect(page).to have_css('.board-card', count: 1)
        end

        it 'only shows group labels in list on group boards' do
          stub_licensed_features(multiple_group_issue_boards: true)

          visit group_boards_path(group)
          wait_for_requests

          expect(page).to have_css('[data-testid="boards-selector"]')
          click_on_create_new_board

          click_button 'Expand'

          page.within('.labels') do
            click_button 'Edit'
            within_testid('labels-select-contents-list') do
              expect(page).to have_content(group_label.title)
              expect(page).not_to have_content(project_label.title)
            end
          end
        end
      end

      context 'with assignee' do
        it 'creates board filtering by assignee' do
          create_board_assignee(user.name)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, user.name)
          expect(page).to have_css('.board-card', count: 1)

          # Does not display assignee in search hint
          filtered_search.click

          page.within('.gl-filtered-search-suggestion-list') do
            expect(page).to have_content('Label')
            expect(page).not_to have_content('Assignee')
          end
        end

        it 'creates board filtering by "Any assignee"' do
          create_board_assignee('Any assignee')

          expect(page).not_to have_css('.gl-filtered-search-token')
          expect(page).to have_css('.board-card', count: 3)
        end
      end

      context 'with weight' do
        let!(:issue_weight_1) { create(:issue, project: project, weight: 1) }
        let!(:issue_weight_0) { create(:issue, project: project, weight: 0) }
        let!(:issue_weight_none) { create(:issue, project: project, weight: nil) }

        it 'creates board filtering by weight' do
          create_board_weight(1)

          expect(page).to have_css('.board-card-title', text: issue_weight_1.title, count: 1)

          # Does not display assignee in search hint
          filtered_search.click

          page.within('.gl-filtered-search-suggestion-list') do
            expect(page).to have_content('Label')
            expect(page).not_to have_content('Weight')
          end
        end

        it 'creates board filtering by "Any" weight' do
          create_board_weight('Any')

          expect(page).to have_css('.board-card', count: 6)
        end

        it 'creates board filtering by "None" weight' do
          create_board_weight('None')

          expect(page).to have_css('.board-card', count: 4)
        end

        it 'creates board filtering by "0" weight' do
          create_board_weight(0)

          expect(page).to have_css('.board-card', count: 1)
        end
      end
    end

    context 'when editing board' do
      it 'edits board name' do
        open_edit_board_modal

        page.within('.modal') do
          fill_in 'board-new-name', with: 'Testing'

          click_button 'Save'
        end

        wait_for_requests

        expect(board_title).to have_content('Testing')
        expect(board.reload.name).to eq('Testing')
      end

      it 'prefills fields' do
        visit project_boards_path(project_2)
        wait_for_all_requests

        open_edit_board_modal(filtered_board.name)

        expect(find_by_testid('selected-milestone')).to have_content(milestone.title)
        expect(find_by_testid('selected-assignee')).to have_content(user.name)
        expect(find_by_testid('selected-weight')).to have_content(2)
      end

      context 'with milestone' do
        it 'sets board milestone' do
          update_board_milestone(milestone.title)

          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, milestone.title)
          expect(page).to have_css('.board-card', count: 1)

          # Does not display milestone in search hint
          filtered_search.click

          page.within('.gl-filtered-search-suggestion-list') do
            expect(page).to have_content('Label')
            expect(page).not_to have_content('Milestone')
          end
        end

        it 'removes milestone filter' do
          update_board_milestone('Don\'t filter milestone')

          expect(find('.gl-filtered-search-scrollable')).not_to have_content(milestone.title)

          find('.board-card', match: :first)

          expect(page).to have_css('.board', count: 2)
          expect(board_column(0)).to have_css('.board-card', count: 2)
          expect(board_column(1)).to have_css('.board-card', count: 1)
        end

        it 'sets board to any milestone' do
          update_board_milestone('Any Milestone')

          expect(find('.gl-filtered-search-scrollable')).not_to have_content(milestone.title)

          find('.board', match: :first)

          expect(board_column(1)).to have_css('.board-card', count: 1)
        end

        it 'sets board to upcoming milestone' do
          update_board_milestone('Upcoming')

          expect(find('.gl-filtered-search-scrollable')).not_to have_content(milestone.title)

          find('.board', match: :first)

          expect(board_column(1)).to have_css('.board-card', count: 0)
        end
      end

      context 'with iteration' do
        let_it_be(:cadence) { create(:iterations_cadence, group: group, active: true, duration_in_weeks: 1, title: 'one week iterations') }
        let_it_be(:iteration) { create(:current_iteration, :skip_future_date_validation, iterations_cadence: cadence, title: 'one test', group: group, start_date: 1.day.ago, due_date: Date.today) }

        it 'sets board iteration' do
          update_board_iteration(iteration.title)

          expect(find('.gl-filtered-search-scrollable')).to have_content(cadence.title)
          expect(page).to have_css('.board-card', count: 0)

          # Does not display iteration in search hint
          filtered_search.click

          page.within('.gl-filtered-search-suggestion-list') do
            expect(page).to have_content(_('Label'))
            expect(page).not_to have_content(_('Iteration'))
          end
        end

        it 'sets board to any iteration' do
          update_board_iteration('Any iteration')

          expect(find('.gl-filtered-search-scrollable')).not_to have_content(iteration.title)

          expect(page).to have_css('.board', count: 2)
          expect(board_column(0)).to have_css('.board-card', count: 2)
          expect(board_column(1)).to have_css('.board-card', count: 1)
        end

        it 'sets board to current iteration' do
          update_board_iteration('Current')

          expect(find('.gl-filtered-search-scrollable')).not_to have_content(iteration.title)
          expect(find('.gl-filtered-search-scrollable')).to have_content('Current')

          expect(board_column(1)).to have_css('.board-card', count: 0)
        end

        it 'sets board to any iteration within cadence' do
          update_board_iteration('Any')

          expect(find('.gl-filtered-search-scrollable')).to have_content(cadence.title)
          expect(find('.gl-filtered-search-scrollable')).to have_content('Any')

          expect(board_column(1)).to have_css('.board-card', count: 0)
        end
      end

      context 'with labels' do
        # let_it_be so the records exist before the outer `before` visits the board
        let_it_be(:label_1) { create(:label, project: project, name: 'Label 1') }
        let_it_be(:label_2) { create(:label, project: project, name: 'Label 2') }
        let_it_be(:issue) { create(:labeled_issue, project: project, labels: [label_1]) }
        let_it_be(:issue_2) { create(:labeled_issue, project: project, labels: [label_2]) }
        let_it_be(:issue_3) { create(:labeled_issue, project: project, labels: [label_1, label_2]) }

        it 'adds label to board' do
          label_title = issue.labels.first.title

          update_board_label(label_title)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, label_title)

          expect(page).to have_css('.board-card', count: 2)
        end

        it 'adds multiple labels to board' do
          label_title = issue.labels.first.title
          label_2_title = issue_2.labels.first.title

          update_board_label(label_title)

          wait_for_all_requests

          update_board_label(label_2_title)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, label_title)
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, label_2_title)

          expect(page).to have_css('.board-card', count: 1)
        end

        it 'can filter by additional labels' do
          label_title = issue.labels.first.title
          label_2_title = issue_2.labels.first.title

          update_board_label(label_title)

          set_filter('label', label_2_title)

          expect(page).to have_css('.board-card', count: 0)
        end

        context 'with group board' do
          it 'only shows group labels in list' do
            stub_licensed_features(multiple_group_issue_boards: true)

            visit group_boards_path(group)
            wait_for_all_requests
            edit_board.click

            page.within('.labels') do
              click_button 'Edit'
              within_testid('labels-select-contents-list') do
                expect(page).to have_content(group_label.title)
                expect(page).not_to have_content(project_label.title)
              end
            end
          end
        end
      end

      context 'with assignee' do
        it 'sets board assignee' do
          update_board_assignee(user.name)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, user.name)

          expect(page).to have_css('.board-card', count: 1)

          # Does not display assignee in search hint
          filtered_search.click

          page.within('.gl-filtered-search-suggestion-list') do
            expect(page).to have_content('Label')
            expect(page).not_to have_content('Assignee')
          end
        end

        it 'sets board to Any assignee' do
          update_board_assignee('Any assignee')

          expect(page).not_to have_css('.gl-filtered-search-token')
          expect(page).to have_css('.board-card', count: 3)
        end
      end

      context 'with weight' do
        let_it_be(:issue_weight_1) { create(:issue, project: project, weight: 1) }

        it 'sets board weight' do
          update_board_weight(1)

          expect(page).to have_css('.gl-filtered-search-token')
          expect(find('.gl-filtered-search-scrollable')).to have_content(:all, '1')

          expect(page).to have_css('.board-card-title', text: issue_weight_1.title, count: 1)

          # Does not display weight in search hint
          filtered_search.click

          page.within('.gl-filtered-search-suggestion-list') do
            expect(page).to have_content('Label')
            expect(page).not_to have_content('Weight')
          end
        end

        it 'sets board to Any weight' do
          update_board_weight('Any')

          expect(page).not_to have_css('.gl-filtered-search-token')

          expect(page).to have_css('.board-card', count: 4)
        end
      end
    end
  end

  context 'when user does not have edit permissions' do
    before do
      visit project_boards_path(project)
      wait_for_requests
    end

    it 'can view board scope' do
      view_scope.click

      page.within('.modal') do
        expect(find('.modal-header')).to have_content('Board configuration')
        expect(page).not_to have_content('Board name')
        expect(page).not_to have_link('Edit')
        expect(page).not_to have_button('Edit')
        expect(page).not_to have_button('Save')
        expect(page).not_to have_button('Cancel')
      end
    end
  end

  context 'with scoped_issue_boards feature disabled' do
    before do
      stub_licensed_features(scoped_issue_board: false)

      project.add_maintainer(user)
      sign_in(user)

      visit project_boards_path(project)
      wait_for_requests
    end

    it 'does not show the scope edit button or the scope input when creating a board', :aggregate_failures do
      expect(page).not_to have_button('Board configuration')

      click_on_create_new_board

      # To make sure the form is shown
      expect(page).to have_field('board-new-name')

      expect(page).not_to have_button('Expand')
    end
  end

  # Create board helper methods
  #
  def create_board_milestone(milestone_title)
    create_board_scope('milestone', milestone_title)
  end

  def create_board_label(label_title)
    create_board_scope('labels', label_title)
  end

  def create_board_weight(weight)
    create_board_scope('weight', weight.to_s)
  end

  def create_board_assignee(assignee_name)
    create_board_scope('assignee', assignee_name)
  end

  def create_board_iteration(iteration_title)
    create_board_scope('iteration', iteration_title)
  end

  # Update board helper methods
  #
  def update_board_milestone(milestone_title)
    update_board_scope('milestone', milestone_title)
  end

  def update_board_label(label_title)
    update_board_scope('labels', label_title)
  end

  def update_board_assignee(assignee_name)
    update_board_scope('assignee', assignee_name)
  end

  def update_board_weight(weight)
    update_board_scope('weight', weight.to_s)
  end

  def update_board_iteration(iteration_title)
    update_board_scope('iteration', iteration_title)
  end

  def create_board_scope(filter, value)
    click_on_create_new_board
    find('#board-new-name').set 'test'

    click_button 'Expand'

    click_value(filter, value)

    click_on_board_modal

    click_button 'Create board'

    expect(page).to have_no_css('.board-config-modal')
  end

  def click_value(filter, value)
    if filter == 'current_iteration'
      current_iteration_checkbox = 'Scope board to current iteration'
      if value
        check(current_iteration_checkbox)
      else
        uncheck(current_iteration_checkbox)
      end
    else
      page.within(".#{filter}") do
        click_button 'Edit'

        if value.is_a?(Array)
          value.each { |value| click_on value }
        elsif filter == 'weight'
          page.within(".gl-new-dropdown-contents") do
            select_listbox_item(value, exact_text: true)
          end
        else
          click_on value
        end
      end
    end
  end

  def click_on_create_new_board
    within_testid('boards-selector') do
      toggle_listbox

      click_button 'Create new board'
    end
  end

  # Unlike `all('.board')[index]`, this is re-queried when the board list re-renders
  def board_column(index)
    find(:xpath, "(//*[@data-testid='board-list']//*[contains(concat(' ', normalize-space(@class), ' '), ' board ')])[#{index + 1}]")
  end

  def open_edit_board_modal(name = 'Project board')
    edit_board.click

    # The board loads state including the name asynchronously. Typing or
    # reading before then races with the form being reset.
    expect(page).to have_field('board-new-name', with: name)
  end

  def update_board_scope(filter, value)
    open_edit_board_modal

    click_value(filter, value)

    click_on_board_modal

    click_button 'Save changes'

    expect(page).to have_no_css('.board-config-modal')
  end

  #
  # Click on modal title to make sure the dropdown is closed (e.g. label scenario)
  #
  def click_on_board_modal
    find('.board-config-modal .modal-title').click
  end

  def set_filter(type, filter_value)
    filter_input.click
    filter_input.set("#{type}:")
    filter_first_suggestion.click # Select `=` operator
    click_on filter_value
    filter_submit.click
  end
end
