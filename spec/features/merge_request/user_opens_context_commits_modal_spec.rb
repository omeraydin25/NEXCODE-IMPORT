# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request > Context commits', :js, feature_category: :code_review_workflow do
  include FilteredSearchHelpers

  let(:user) { create(:user) }
  let(:project) { create(:project, :public, :repository) }
  let(:merge_request) { create(:merge_request, source_project: project) }

  before do
    project.add_developer(user)

    sign_in(user)

    visit commits_project_merge_request_path(project, merge_request)
  end

  it 'opens modal' do
    click_button 'Add previously merged commits'

    expect(page).to have_selector('#add-review-item')
    expect(page).to have_content('Add or remove previously merged commits')
  end

  it 'filters the commits by the search term' do
    click_button 'Add previously merged commits'

    within('#add-review-item') do
      expect(page).to have_content('Feature added')

      submit_search_term('binary')

      expect(page).to have_css('li.commit', count: 1)
      expect(page).to have_content('Binary file added')
    end
  end
end
