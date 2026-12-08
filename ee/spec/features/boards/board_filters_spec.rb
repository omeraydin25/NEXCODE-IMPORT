# frozen_string_literal: true

require 'spec_helper'

# The filters themselves are covered by the MSW integration specs in
# ee/spec/frontend/integration/boards/filters/. Hiding a token for an unlicensed feature is
# decided by the backend, which MSW mocks, so that stays here.
RSpec.describe 'Issue board filters', :js, feature_category: :planning_views do
  include FilteredSearchHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: group) }

  before do
    stub_licensed_features(epics: true, iterations: false, issuable_health_status: true)
    sign_in(user)
  end

  shared_examples 'hides the iteration filter' do
    it 'does not show the iteration filter option' do
      visit page_path
      expect(page).to have_testid('board-list')

      click_filtered_search_bar

      expect_suggestion('Epic')
      expect_no_suggestion('Iteration')
    end
  end

  context 'in project board' do
    let(:board) { create(:board, project: project) }
    let(:page_path) { project_board_path(project, board) }

    it_behaves_like 'hides the iteration filter'
  end

  context 'in group board' do
    let(:board) { create(:board, group: group) }
    let(:page_path) { group_board_path(group, board) }

    it_behaves_like 'hides the iteration filter'
  end
end
