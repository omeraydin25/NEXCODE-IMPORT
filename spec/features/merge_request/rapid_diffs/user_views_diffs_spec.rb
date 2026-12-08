# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'User views rapid diffs', :js, feature_category: :code_review_workflow do
  let(:merge_request) do
    create(:merge_request_with_diffs, source_project: project, target_project: project, source_branch: 'merge-test')
  end

  let_it_be(:project) { create(:project, :public, :repository) }
  let(:diffs) { merge_request.diffs }

  before do
    visit(diffs_project_merge_request_path(project, merge_request))
  end

  it_behaves_like 'Rapid Diffs application'

  it 'highlights no file in the file browser' do
    page.assert_selector('diff-file-mounted', count: diffs.diff_files.size, visible: :all)

    find('body').send_keys('j')
    all('[data-testid="file-row"]', minimum: 2)[1].click

    expect(page).to have_no_css('[data-testid="file-row"][aria-current="true"]')
  end
end
