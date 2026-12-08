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

  describe 'I search through work items and I see pagination', :js do
    before do
      stub_const('SearchService::DEFAULT_PER_PAGE', 2)
      create_list(:issue, 3, project: project, title: 'initial')

      ensure_elasticsearch_index!
    end

    it "has a pagination" do
      visit dashboard_projects_path

      submit_search('initial')
      select_search_scope('Work items')

      expect(page).to have_selector('.gl-pagination .js-pagination-page', count: 2)
    end
  end

  describe 'I search through the notes and I see pagination' do
    before do
      stub_const('SearchService::DEFAULT_PER_PAGE', 2)
      issue = create(:issue, project: project, title: 'initial')
      create_list(:note, 3, noteable: issue, project: project, note: 'foo')

      ensure_elasticsearch_index!
    end

    it "has a pagination" do
      visit dashboard_projects_path

      submit_search('foo')
      select_search_scope('Comments')

      expect(page).to have_selector('.gl-pagination .js-pagination-page', count: 2)
    end
  end
end
