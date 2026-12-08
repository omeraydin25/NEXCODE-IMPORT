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

  describe 'I search through the commits' do
    before do
      project.repository.index_commits_and_blobs
      ensure_elasticsearch_index!
    end

    it 'finds commits' do
      visit dashboard_projects_path

      submit_search('add')
      select_search_scope('Commits')

      expect(page).to have_selector('.commit-list > .commit')
      expect(page).to have_text project.full_name
    end

    it 'shows proper page 2 results' do
      visit dashboard_projects_path

      submit_search('add')
      select_search_scope('Commits')

      expected_message = "Merge branch 'tree_helper_spec' into 'master'"

      expect(page).not_to have_content(expected_message)

      find_by_testid('kaminari-pagination-next').click

      expect(page).to have_content(expected_message)
    end
  end
end
