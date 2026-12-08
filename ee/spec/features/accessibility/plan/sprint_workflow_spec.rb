# frozen_string_literal: true

require 'spec_helper'

# Accessibility Test for Golden User Journey: Sprint Workflow
#
# Purpose: Golden user journey for planning and executing sprints using milestones, iterations, and boards in GitLab

RSpec.describe 'Accessibility: Sprint Workflow', :js, feature_category: :team_planning do
  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user, maintainer_of: group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:milestone) do
    create(:milestone, title: 'Milestone 1', start_date: Date.current, due_date: Date.tomorrow, project: project)
  end

  before do
    sign_in(user)
  end

  context 'when burndown tracking' do
    let_it_be(:open_issue) { create(:issue, project: project, milestone: milestone) }
    let_it_be(:closed_issue) do
      create(:issue, :closed, closed_at: Date.current, project: project, milestone: milestone)
    end

    before do
      stub_licensed_features(milestone_charts: true)
    end

    it 'passes axe automated accessibility testing' do
      visit(project_milestone_path(project, milestone))

      expect(page).to have_css('.burndown-chart')
      expect(page).to be_axe_clean.within('#content-body')
    end
  end

  context 'when iterations' do
    let_it_be(:iteration_cadence) { create(:iterations_cadence, group: group) }
    let_it_be(:iteration) { create(:iteration, iterations_cadence: iteration_cadence, group: group) }

    before do
      stub_licensed_features(iterations: true)
      visit group_iteration_cadences_path(group)
    end

    context 'when viewing an existing iteration' do
      it 'passes axe automated accessibility testing' do
        expect(page).to have_css("[data-testid='cadence-options-button']")
        within_testid('crud-title') do
          click_button(iteration_cadence.title)
        end

        expect(page).to have_css('[data-testid="iteration-item"]')
        expect(page).to be_axe_clean.within('#content-body')

        find_by_testid('iteration-item').click
        expect(page).to have_css('[data-testid="iteration-title"]')
        expect(page).to be_axe_clean.within('#content-body')
      end
    end

    context 'when creating a new iteration cadence' do
      it 'passes axe automated accessibility testing' do
        expect(page).to have_text(iteration_cadence.title)
        click_link('New iteration cadence')

        expect(page).to have_css("[data-testid='iteration-cadence-title-field']")
        expect(page).to be_axe_clean.within('#content-body')
      end
    end
  end

  context 'when sprint boards' do
    let_it_be(:board) { create(:board, project: project) }
    let_it_be(:testing_label) { create(:label, project: project, name: 'Testing') }
    let_it_be(:testing_list) { create(:list, board: board, label: testing_label, position: 0) }
    let_it_be(:board_issue) do
      create(:issue, project: project, title: 'Board issue', labels: [testing_label], milestone: milestone)
    end

    let(:testing_list_selector) do
      "[data-testid='board-list'][data-list-id='gid://gitlab/List/#{testing_list.id}']"
    end

    before do
      visit project_board_path(project, board)
    end

    it 'passes axe automated accessibility testing' do
      expect(page).to have_css("#{testing_list_selector} [data-testid='board-card']", text: board_issue.title)

      # Skipping aria-hidden-focus due to https://gitlab.com/gitlab-org/gitlab/-/work_items/592253
      expect(page).to be_axe_clean.within('#content-body').skipping :'empty-heading', :'aria-hidden-focus'
    end
  end
end
