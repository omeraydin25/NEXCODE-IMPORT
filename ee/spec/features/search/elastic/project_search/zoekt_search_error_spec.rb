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

  describe 'renders error when zoekt search fails', :zoekt_settings_enabled do
    let(:query) { 'test' }
    let(:search_service) do
      instance_double(Search::ProjectService,
        scope: 'blobs',
        use_elasticsearch?: true,
        use_zoekt?: true,
        elasticsearchable_scope: project,
        search_type: 'zoekt'
      )
    end

    let_it_be(:zoekt_node, freeze: false) { create(:zoekt_node) }

    let(:results) do
      Search::Zoekt::SearchResults.new(user, query, nil, project_id: project.id,
        node_id: zoekt_node.id)
    end

    before do
      sign_in(user)

      allow_next_instance_of(SearchService) do |service|
        allow(service).to receive_messages(search_service: search_service, search_results: results)
      end

      allow(::Gitlab::Search::Zoekt::Client.instance).to receive(:search)
          .and_return(Gitlab::Search::Zoekt::Response.new({ Error: 'failed to parse query' }, code: 400))
      visit search_path(search: query, project_id: project.id)
    end

    it 'renders error information' do
      expect(page).to have_content('A problem has occurred')
      expect(page).to have_link(
        'What is the supported syntax',
        href: help_page_path('user/search/exact_code_search.md', anchor: 'syntax')
      )
    end

    it 'sets tab count to 0' do
      within_testid('search-filter') do
        link = find_link 'Code'

        expect(link).to have_text('0')
      end
    end
  end
end
