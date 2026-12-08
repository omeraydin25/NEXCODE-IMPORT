# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Related issues', :js, feature_category: :team_planning do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project_empty_repo, :public) }
  let_it_be(:project_b) { create(:project_empty_repo, :public) }
  let_it_be(:project_unauthorized) { create(:project_empty_repo, :public) }
  let_it_be(:issue_a) { create(:issue, project: project) }
  let_it_be(:issue_b) { create(:issue, project: project) }
  let_it_be(:issue_project_b_a) { create(:issue, project: project_b) }
  let_it_be(:issue_project_unauthorized_a) { create(:issue, project: project_unauthorized) }

  context 'when user has permission to manage related issues' do
    before do
      project.add_maintainer(user)
      project_b.add_maintainer(user)
      sign_in(user)
    end

    # Grouping by relationship type and the add form are covered by
    # ee/spec/frontend/integration/work_items/details/linked_items_spec.js.
    context 'when the issue is blocked by another issue' do
      before do
        create(:work_item_link, source: WorkItem.find(issue_b.id), target: WorkItem.find(issue_a.id),
          link_type: :blocks)
        visit project_issue_path(project, issue_a)
        # The close action only warns once the linked items query has loaded the blocker.
        find('h3', text: 'Blocked by')
      end

      context 'when clicking the top `Close issue` button in the issue header', :aggregate_failures do
        it 'shows a modal to confirm closing the issue' do
          click_button 'More actions', match: :first
          click_button 'Close issue', match: :first

          within('.modal-content', visible: true) do
            expect(page).to have_css('h2', text: 'Are you sure you want to close this blocked issue?')
            expect(page).to have_link("##{issue_b.iid}")

            click_button 'Yes, close issue'
          end

          expect(page).to have_css('.gl-badge', text: 'Closed')
          expect(page).not_to have_selector('.modal-content', visible: :visible)
        end
      end
    end

    context 'with EE linked items shared behaviors' do
      let(:work_item) { WorkItem.find(issue_a.id) }
      let(:linked_item) { WorkItem.find(issue_b.id) }

      before do
        stub_licensed_features(blocked_work_items: true)
        visit project_issue_path(project, issue_a)
      end

      it_behaves_like 'work items linked items blocking relationships'
    end
  end
end
