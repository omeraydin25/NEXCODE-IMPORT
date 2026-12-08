# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Issues > User edits issue", :js, feature_category: :team_planning do
  let_it_be_with_reload(:project) { create(:project_empty_repo, :public) }
  let_it_be_with_reload(:user) { create(:user) }
  let_it_be_with_reload(:label_assigned) { create(:label, project: project, title: 'verisimilitude') }
  let_it_be(:label_unassigned) { create(:label, project: project, title: 'syzygy') }
  let_it_be_with_reload(:issue) do
    create(:issue, project: project, author: user, assignees: [user], labels: [label_assigned])
  end

  context 'with authorized user' do
    before do
      project.add_developer(user)
      sign_in(user)
    end

    describe 'edit description' do
      it 'places focus on the web editor' do
        visit project_issue_path(project, issue)

        click_button 'Edit title and description'

        expect(page).to have_field('Title')
        expect(page).to have_field('Description')

        click_button('Switch to rich text editing', match: :first)

        expect(page).to have_css('[data-testid="content_editor_editablebox"]')

        refresh

        click_button 'Edit title and description'

        expect(page).to have_css('[data-testid="content_editor_editablebox"]')

        click_button('Switch to plain text editing', match: :first)

        expect(page).to have_field('Description')
      end
    end

    describe 'update labels' do
      before do
        visit project_issue_path(project, issue)
      end

      it 'can remove label without removing label added via quick action', :aggregate_failures do
        fill_in 'Add a reply', with: '/label ~syzygy'
        click_button 'Comment'

        expect(page).to have_text('added syzygy label just now')

        within_testid('work-item-labels') do
          within '.gl-label', text: 'verisimilitude' do
            click_button 'Remove label'
          end

          expect(page).to have_link('syzygy')
          expect(page).not_to have_link('verisimilitude')
        end

        expect(page).to have_text('removed verisimilitude label')
        expect(page).not_to have_text('removed syzygy verisimilitude labels')
      end
    end
  end
end
