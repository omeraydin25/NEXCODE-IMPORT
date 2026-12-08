# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'User views rapid diffs one file at a time', :js, feature_category: :code_review_workflow do
  let_it_be(:project) { create(:project, :public, :repository) }

  let(:user) { create(:user, :with_namespace, view_diffs_file_by_file: true) }
  let(:merge_request) do
    create(:merge_request_with_diffs, source_project: project, target_project: project, source_branch: 'merge-test')
  end

  before do
    sign_in(user)
    visit(diffs_project_merge_request_path(project, merge_request))
  end

  def highlighted_row(file_id)
    "[data-testid='file-row'][aria-current='true'][data-file-row='#{file_id}']"
  end

  it 'highlights the shown file in the file browser' do
    first_file_id = find('diff-file')[:id]
    expect(page).to have_css(highlighted_row(first_file_id))

    find('body').send_keys('j')

    expect(page).to have_no_css("diff-file[id='#{first_file_id}']")
    expect(page).to have_css(highlighted_row(find('diff-file')[:id]))
    expect(page).to have_css('[data-testid="file-row"][aria-current="true"]', count: 1)
  end
end
