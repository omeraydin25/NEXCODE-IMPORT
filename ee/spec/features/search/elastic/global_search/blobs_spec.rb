# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Global elastic search', :elastic, :js, :sidekiq_inline, :disable_rate_limiter,
  feature_category: :global_search do
  let_it_be(:user) { create(:user) }

  let_it_be_with_refind(:project) { create(:project, :repository, :wiki_repo, namespace: user.namespace) }

  before_all do
    project.add_maintainer(user)
  end

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

    sign_in(user)
  end

  describe 'I search through the blobs' do
    before do
      project.repository.index_commits_and_blobs

      ensure_elasticsearch_index!
    end

    it "finds files" do
      visit dashboard_projects_path

      submit_search('application.js')
      select_search_scope('Code')

      expect(page).to have_selector('.file-content .code')
      expect(page).to have_selector("span.line[data-lang='javascript']")
      expect(page).to have_button('Copy file path')
    end

    it 'ignores nonexistent projects from stale index' do
      stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
      project_2 = create(:project, :repository, :wiki_repo)

      project_2.repository.create_file(
        user,
        'thing.txt',
        ' function application.js ',
        message: 'supercalifragilisticexpialidocious',
        branch_name: 'master')

      project_2.repository.index_commits_and_blobs

      ensure_elasticsearch_index!

      project_2.destroy!

      visit dashboard_projects_path

      submit_search('application.js')

      expect(page).not_to have_content 'supercalifragilisticexpialidocious'
    end
  end
end
