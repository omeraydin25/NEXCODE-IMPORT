# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Issue Detail', :js, feature_category: :team_planning do
  let_it_be_with_refind(:project) { create(:project, :public) }

  let(:user)     { create(:user) }
  let(:incident) { create(:incident, project: project, author: user) }

  describe 'user updates `issue_type` via the issue type dropdown' do
    let_it_be(:reporter) { create(:user) }

    before_all do
      project.add_reporter(reporter)
    end

    describe 'when an incident `issue_type` is edited' do
      before do
        sign_in(user)
        visit project_issue_path(project, incident)
        wait_for_requests
      end

      context 'by non-member author' do
        it 'cannot edit issuable' do
          expect(page).to have_no_button('Edit title and description')
        end
      end

      context 'by reporter' do
        let(:user) { reporter }

        it 'routes the user to the issue details page when the `issue_type` is set to issue' do
          open_issue_edit_form

          within_testid('issuable-form') do
            update_type_select('Incident', 'Issue')
          end

          expect(page).to have_current_path(project_work_item_path(project, incident.iid))
        end
      end
    end
  end

  def update_type_select(from, to)
    click_button from
    find_by_testid('issue-type-list-item', text: to).click
    click_button 'Save changes'

    wait_for_requests
  end

  def open_issue_edit_form
    wait_for_requests
    click_button 'Edit title and description'
    wait_for_requests
  end
end
