# frozen_string_literal: true

require 'spec_helper'

# Accessibility Test for Golden User Journey: Sprint Workflow
#
# Purpose: Golden user journey for planning and executing sprints using milestones, iterations, and boards in GitLab

RSpec.describe 'Accessibility: Sprint Workflow', :js, feature_category: :team_planning do
  let_it_be(:project_maintainer) { create(:user, :with_namespace) }
  let_it_be(:project) { create(:project) }
  let_it_be(:issue) { create(:issue, project: project) }
  let(:milestone) { create(:milestone, title: 'Milestone 1', project: project) }

  before_all do
    project.add_maintainer(project_maintainer)
  end

  before do
    sign_in(project_maintainer)
  end

  context 'when visits a milestone' do
    it 'passes axe automated accessibility testing' do
      visit(project_milestone_path(project, milestone))
      expect(page).to have_css('[data-testid="milestone-title-content"]')

      click_button('Milestone actions')
      expect(page).to have_text('Copy milestone ID')
      # Skipping listitem due to https://gitlab.com/gitlab-org/gitlab/-/work_items/639872
      expect(page).to be_axe_clean.within('#content-body').skipping :listitem
    end
  end

  context 'when assigning a milestone to an existing work item' do
    it 'passes axe automated accessibility testing' do
      visit project_issue_path(project, issue)
      expect(page).to have_css('[data-testid="detail-layout-sidebar"]')

      within_testid('work-item-milestone') do
        click_button 'Edit'

        expect(page).to have_text('Select milestone')
        expect(page).to be_axe_clean.within_testid('work-item-milestone')
      end
    end
  end

  context 'when assigning a milestone to a new work item' do
    it 'passes axe automated accessibility testing' do
      visit new_project_issue_path(project)
      expect(page).to have_css('[data-testid="detail-layout-sidebar"]')

      within_testid('work-item-milestone') do
        click_button 'Edit'

        expect(page).to have_text('Select milestone')
        expect(page).to be_axe_clean.within_testid('work-item-milestone')
      end
    end
  end
end
