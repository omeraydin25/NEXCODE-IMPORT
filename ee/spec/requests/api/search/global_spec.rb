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

  describe 'GET /search' do
    let(:endpoint) { '/search' }

    before do
      stub_application_setting(global_search_block_anonymous_searches_enabled: true)
      stub_ee_application_setting(global_search_limited_indexing_enabled: true)
    end

    it_behaves_like 'support for elasticsearch timeouts'

    context 'when Gitlab::Search::Client::ConnectionError is raised' do
      before do
        allow_next_instance_of(SearchService) do |service|
          allow(service).to receive(:search_objects)
            .and_raise(::Gitlab::Search::Client::ConnectionError.new('connection failed'))
        end
      end

      it 'returns service unavailable error' do
        get api(endpoint, user), params: { scope: 'issues', search: 'test' }

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(json_response['message']).to eq('Search is currently unavailable. Please try again later.')
      end
    end

    context 'with correct params' do
      context 'when elasticsearch is disabled' do
        it_behaves_like 'elasticsearch disabled'

        it 'sets global search information for logging' do
          expect(Gitlab::Instrumentation::GlobalSearchApi).to receive(:set_information).with(
            type: 'basic',
            level: 'global',
            scope: 'issues',
            search_duration_s: a_kind_of(Numeric)
          )

          get api(endpoint, user), params: { scope: 'issues', search: 'john doe' }
        end
      end

      context 'when elasticsearch is enabled', :elastic_delete_by_query, :sidekiq_inline do
        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
        end

        context 'when elasticsearch_limit_indexing is on' do
          before do
            stub_ee_application_setting(elasticsearch_limit_indexing: true)
          end

          context 'and namespace is indexed' do
            before_all do
              create :elasticsearch_indexed_namespace, namespace: group
            end

            it_behaves_like 'elasticsearch enabled', level: :global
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
              level: 'global',
              scope: 'issues',
              search_duration_s: a_kind_of(Numeric)
            )

            get api(endpoint, user), params: { scope: 'issues', search: 'john doe' }
          end

          it_behaves_like 'perform_search event recorded',
            scope: 'issues', search_type: 'advanced', level: 'global', search: 'john doe'
        end
      end

      context 'when zoekt is enabled', :zoekt_settings_enabled, :zoekt_cache_disabled do
        it_behaves_like 'exact code search enabled', level: :global
      end
    end

    context 'with search_type param' do
      using RSpec::Parameterized::TableSyntax

      subject(:search) do
        get api(endpoint, user), params: { scope: scope, search: 'john doe', search_type: search_type }
      end

      where(:search_type, :scope, :use_elastic, :use_zoekt, :error_expected) do
        'basic'     | 'blobs'  | false | false | true
        'advanced'  | 'blobs'  | false | false | true
        'advanced'  | 'blobs'  | true  | false | false
        'zoekt'     | 'blobs'  | false | false | true
        'zoekt'     | 'blobs'  | false | true  | false
        'zoekt'     | 'issues' | false | true  | true
      end

      with_them do
        before do
          allow_next_instance_of(SearchService) do |search_service|
            allow(search_service).to receive_messages(
              use_elasticsearch?: use_elastic, use_zoekt?: use_zoekt, scope: scope, search_objects: []
            )
          end
        end

        it 'returns correct response' do
          search

          if error_expected
            expect(response).to have_gitlab_http_status(:bad_request)
          else
            expect(response).not_to have_gitlab_http_status(:bad_request)
          end
        end
      end
    end

    context 'for work_items scope with unavailable types' do
      let_it_be(:issue) { create(:issue, project: project, title: 'test issue') }

      context 'for non-MCP request' do
        it 'returns bad request when requesting unavailable work item types' do
          get api(endpoint, user), params: { scope: 'work_items', search: 'test', type: ['nonexistent'] }

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq(
            '400 Bad request - All requested work item types are unavailable or do not exist'
          )
        end
      end

      context 'for mcp request' do
        it 'returns empty array when requesting unavailable work item types' do
          get api(endpoint, oauth_access_token: token), env: mcp_tool_dispatch_env,
            params: { scope: 'work_items', search: 'test', type: ['nonexistent'] }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to eq([])
        end

        it 'returns results when requesting available work item types' do
          get api(endpoint, oauth_access_token: token), env: mcp_tool_dispatch_env,
            params: { scope: 'work_items', search: 'test', type: ['issue'] }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.size).to eq(1)
          expect(json_response.first['title']).to eq('test issue')
        end
      end
    end
  end
end
