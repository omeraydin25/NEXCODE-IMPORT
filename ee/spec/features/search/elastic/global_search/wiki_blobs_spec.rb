# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Global elastic search', :elastic, :js, :sidekiq_inline, :disable_rate_limiter,
  feature_category: :global_search do
  let_it_be(:user) { create(:user) }

  let(:project) { create(:project, :repository, :wiki_repo, namespace: user.namespace) }

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

    project.add_maintainer(user)
    sign_in(user)
  end

  describe 'I search through the wiki blobs' do
    include WikiHelpers
    # `freeze: false` is required here: `GroupWiki` is not an ActiveRecord
    # record and is mutated during indexing (`disk_path` etc.); freezing raises
    # FrozenError and reload/refind are no-ops on it. Keep as-is (see
    # gitlab-org/gitlab#602925).
    let_it_be(:group_wiki, freeze: false) { create(:group_wiki) }

    before do
      stub_group_wikis(true)
      group_wiki.container.add_maintainer(user)
      [group_wiki, project.wiki].each do |wiki|
        wiki.create_page('test.md', '# term')
        wiki.index_wiki_blobs
      end
      ensure_elasticsearch_index!
    end

    it 'finds wiki pages from groups and projects' do
      visit dashboard_projects_path

      submit_search('term')
      select_search_scope('Wiki')

      expect(page).to have_selector('.search-result-row .description', text: 'term').twice
      expect(page).to have_link('test').twice
    end
  end
end
