# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project elastic search', :js, :elastic, :disable_rate_limiter, feature_category: :global_search do
  let_it_be(:user, freeze: false) { create(:user, maintainer_of: project) }
  let_it_be(:project, freeze: false) { create(:project, :repository, :wiki_repo, namespace: user.namespace) }

  before do
    stub_ee_application_setting(
      elasticsearch_search: true,
      elasticsearch_indexing: true
    )
    sign_in(user)
  end

  describe 'displays Advanced Search status' do
    before do
      visit search_path(project_id: project.id, repository_ref: repository_ref, scope: scope, search: 'test')
    end

    context "when `repository_ref` is the default branch" do
      let(:repository_ref) { project.default_branch }
      let(:scope) { "" }

      it 'displays that advanced search is enabled' do
        expect(page).to have_content('Advanced search is enabled.')
      end
    end

    context "when `repository_ref` isn't the default branch" do
      let(:repository_ref) { Gitlab::Git::SHA1_BLANK_SHA }
      let(:scope) { "blobs" }

      it 'displays that exact code search is disabled' do
        expect(page).to have_content('Advanced search is disabled')
        expect(page).to have_link('Learn more.',
          href: help_page_path('user/search/advanced_search.md', anchor: 'syntax'))
      end
    end

    context "when `repository_ref` is unset" do
      let(:repository_ref) { "" }
      let(:scope) { "" }

      it 'displays that advanced search is enabled' do
        wait_for_requests
        expect(page).to have_text('Advanced search is enabled')
      end
    end
  end

  describe 'when zoekt is not enabled' do
    before do
      visit project_path(project)
      ensure_elasticsearch_index!

      submit_dashboard_search('test')
      select_search_scope('Code')
    end

    it 'does not display exact code search is enabled' do
      expect(page).to have_text('Advanced search is enabled')
      expect(page).not_to have_text('Exact code search (powered by Zoekt) is enabled')
    end
  end
end
