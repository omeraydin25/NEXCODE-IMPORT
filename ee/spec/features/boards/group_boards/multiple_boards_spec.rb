# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Multiple Issue Boards', :js, feature_category: :planning_views do
  include ListboxHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :public, maintainers: user) }
  let_it_be(:board) { create(:board, group: group, name: 'Board1') }
  let_it_be(:board2) { create(:board, group: group, name: 'Board2') }

  before do
    stub_licensed_features(multiple_group_issue_boards: true)
    sign_in(user)

    visit group_boards_path(group)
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
      expect(page).to have_css('[aria-current="page"]', text: 'Issue boards')
    end
  end
end
