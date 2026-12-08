# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Search, :clean_gitlab_redis_rate_limiting, factory_default: :keep, feature_category: :global_search do
  include ProjectForksHelper

  let_it_be(:user) { create(:user, developer_of: group) }
  let_it_be(:group) { create(:group) }
  let_it_be(:label) { create(:label, group: group) }
  let_it_be(:project, freeze: false) do
    create(:project, :public, :repository, :wiki_repo, name: 'awesome project', group: group)
  end

  let_it_be(:forked_project) { fork_project(project, nil, repository: true) }
  let_it_be(:milestone) { create(:milestone, project: project) }
  let_it_be(:token) { create(:oauth_access_token, user: user, scopes: [:mcp]) }

  include_context 'with EE API search shared examples'

  describe "GET /groups/:id/-/search" do
    let(:endpoint) { "/groups/#{group.id}/-/search" }

    it_behaves_like 'support for elasticsearch timeouts'

    context 'with correct params' do
      context 'when elasticsearch is disabled' do
        it_behaves_like 'elasticsearch disabled'
      end

      context 'when elasticsearch is enabled', :elastic_delete_by_query, :sidekiq_inline do
        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
          stub_application_setting(global_search_block_anonymous_searches_enabled: true)
          stub_ee_application_setting(global_search_limited_indexing_enabled: true)
        end

        context 'when elasticsearch_limit_indexing is on' do
          before do
            stub_ee_application_setting(elasticsearch_limit_indexing: true)
          end

          context 'when the namespace is indexed' do
            before_all do
              create :elasticsearch_indexed_namespace, namespace: group
            end

            it_behaves_like 'elasticsearch enabled', level: :group
          end

          context 'when the namespace is not indexed' do
            it_behaves_like 'elasticsearch disabled'
          end
        end

        context 'when elasticsearch_limit_indexing is off' do
          before do
            stub_ee_application_setting(elasticsearch_limit_indexing: false)
          end

          # Routing matrix is covered by `ApplicationSetting#search_using_elasticsearch?`.
          it 'routes the search through Elasticsearch' do
            expect(Gitlab::Instrumentation::GlobalSearchApi).to receive(:set_information).with(
              type: 'advanced',
              level: 'group',
              scope: 'issues',
              search_duration_s: a_kind_of(Numeric)
            )

            get api(endpoint, user), params: { scope: 'issues', search: 'john doe' }
          end
        end
      end

      context 'when zoekt is enabled', :zoekt_settings_enabled, :zoekt_cache_disabled do
        it_behaves_like 'exact code search enabled', level: :group
      end

      context 'when blobs scope is requested but is not available for this search' do
        before do
          stub_ee_application_setting(
            elasticsearch_search: true,
            elasticsearch_indexing: true,
            elasticsearch_limit_indexing: true
          )
        end

        it 'returns bad request' do
          get api(endpoint, user), params: { scope: 'blobs', search: 'awesome', search_type: 'advanced' }

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to include('Advanced search is not available')
        end
      end
    end
  end
end
