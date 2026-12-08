# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Multiple Issue Boards', :js, feature_category: :planning_views do
  include ListboxHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, maintainers: user) }
  let_it_be(:board) { create(:board, name: 'board1', project: project) }
  let_it_be(:board2) { create(:board, name: 'board2', project: project) }

  before do
    sign_in(user)

    visit project_boards_path(project)
  end

  it 'maintains sidebar state over board switch' do
    expect(find_by_testid('boards-selector')).to have_text(board.name)
    expect_boards_nav_active

    within_testid('boards-selector') do
      toggle_listbox
      select_listbox_item(board2.name)
    end

    expect(find_by_testid('boards-selector')).to have_text(board2.name)
    expect_boards_nav_active
  end

  def expect_boards_nav_active
    within_testid('super-sidebar') do
      expect(page).to have_css('[aria-current="page"]', text: _('Issue boards'))
    end
  end
end
