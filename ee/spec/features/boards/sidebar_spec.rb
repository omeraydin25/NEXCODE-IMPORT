# frozen_string_literal: true

require 'spec_helper'

# The drawer is covered in ee/spec/frontend/integration/boards/drawer/. This stays here because
# opening list settings with the drawer open raises an unhandled promise rejection, which fails
# the integration harness.
RSpec.describe 'Issue Boards', :js, feature_category: :planning_views do
  include BoardHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:development) { create(:label, project: project, name: 'Development') }
  let_it_be(:issue) { create(:labeled_issue, project: project, labels: [development]) }
  let_it_be(:board) { create(:board, project: project) }
  let_it_be(:list) { create(:list, board: board, label: development, position: 0) }

  let(:card) { find('[data-testid="board-list"]:nth-child(2)').find('.board-card:nth-child(1)') }

  before do
    project.add_maintainer(user)

    page.driver.browser.manage.window.resize_to(1920, 1080)

    sign_in user
  end

  context 'when opening sidebars' do
    it 'closes drawer when opening settings sidebar and vice versa' do
      visit project_board_path(project, board)
      wait_for_requests

      click_card(card)

      expect(page).to have_testid('work-item-detail-panel')

      page.within(find('[data-testid="board-list"]:nth-child(2)')) do
        click_button('Edit list settings')
      end

      expect(page).to have_css('.js-board-settings-sidebar')
      expect(page).not_to have_testid('work-item-detail-panel')

      click_card(card)

      expect(page).to have_testid('work-item-detail-panel')
      expect(page).not_to have_css('.js-board-settings-sidebar')
    end
  end
end
