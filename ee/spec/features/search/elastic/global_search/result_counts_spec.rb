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

  describe 'I search globally' do
    before do
      create(:issue, project: project, title: 'project issue')
      ensure_elasticsearch_index!
    end

    context 'when hide_search_scope_counts is disabled' do
      before do
        stub_feature_flags(hide_search_scope_counts: false)

        visit dashboard_projects_path

        submit_search('project')
      end

      it 'displays result counts for all categories' do
        expect(page).to have_content('Projects 1')
        expect(page).to have_content('Work items')
        expect(page).to have_content('Merge requests 0')
        expect(page).to have_content('Milestones 0')
        expect(page).to have_content('Comments 0')
        expect(page).to have_content('Code 0')
        expect(page).to have_content('Commits 0')
        expect(page).to have_content('Wiki 0')
        expect(page).to have_content('Users 0')
      end
    end

    context 'when hide_search_scope_counts is enabled' do
      before do
        stub_feature_flags(hide_search_scope_counts: true)

        visit dashboard_projects_path

        submit_search('project')
      end

      it 'displays a result count only for the active scope' do
        within_testid('search-filter') do
          expect(page).to have_testid('pill-badge', count: 1)
          expect(find_by_testid('nav-item', text: 'Projects')).to have_testid('pill-badge', text: '1')
          expect(find_by_testid('nav-item', text: 'Merge requests')).to have_no_testid('pill-badge')
        end
      end
    end
  end
end
