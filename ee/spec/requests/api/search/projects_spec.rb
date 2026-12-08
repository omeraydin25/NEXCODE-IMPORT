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

  describe "GET /projects/:id/-/search" do
    let(:endpoint) { "/projects/#{project.id}/-/search" }

    it_behaves_like 'support for elasticsearch timeouts'

    shared_examples_for 'search enabled' do
      context 'for wiki_blobs scope' do
        before do
          wiki = create(:project_wiki, project: project)
          create(:wiki_page, wiki: wiki, title: 'home', content: "Awesome page")

          get api(endpoint, user), params: { scope: 'wiki_blobs', search: 'awesome' }
        end

        it_behaves_like 'response is correct', schema: 'public_api/v4/wiki_blobs'
      end

      context 'for commits scope' do
        before do
          get api(endpoint, user), params: { scope: 'commits', search: 'folder' }
        end

        it_behaves_like 'response is correct', schema: 'public_api/v4/commits_details', size: 2
      end

      context 'for blobs scope' do
        it_behaves_like 'response is correct', schema: 'public_api/v4/blobs', size: 2 do
          before do
            get api(endpoint, user), params: { scope: 'blobs', search: 'monitors' }
          end
        end

        context 'with filters' do
          it 'by filename' do
            get api(endpoint, user), params: { scope: 'blobs', search: 'mon filename:PROCESS.md' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(2)
            expect(json_response.first['path']).to eq('PROCESS.md')
            expect(json_response.first['filename']).to eq('PROCESS.md')
          end

          it 'by path' do
            get api(endpoint, user), params: { scope: 'blobs', search: 'mon path:files/markdown' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(8)
          end

          it 'by extension' do
            get api(endpoint, user), params: { scope: 'blobs', search: 'mon extension:md' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(11)
          end

          it 'by ref' do
            get api(endpoint, user),
              params: { scope: 'blobs', search: 'This file is used in tests for ci_environments_status',
                        ref: 'pages-deploy' }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(1)
          end
        end
      end
    end

    context 'with correct params' do
      context 'when elasticsearch is disabled' do
        it_behaves_like 'search enabled'
        it_behaves_like 'merge request filters are rejected'
      end

      context 'when elasticsearch is enabled', :elastic_delete_by_query do
        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
        end

        context 'when elasticsearch_limit_indexing is on' do
          before do
            stub_ee_application_setting(elasticsearch_limit_indexing: true)
          end

          context 'when the project is indexed' do
            before_all do
              create :elasticsearch_indexed_project, project: project
            end

            it_behaves_like 'elasticsearch enabled', level: :project
          end

          context 'when the project is not indexed' do
            it_behaves_like 'search enabled'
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
              level: 'project',
              scope: 'issues',
              search_duration_s: a_kind_of(Numeric)
            )

            get api(endpoint, user), params: { scope: 'issues', search: 'john doe' }
          end
        end
      end

      context 'when zoekt is enabled', :zoekt_settings_enabled, :zoekt_cache_disabled do
        it_behaves_like 'exact code search enabled', level: :project
      end

      context 'when search_type=advanced is requested but elasticsearch is disabled' do
        before do
          stub_ee_application_setting(elasticsearch_search: false, elasticsearch_indexing: false)
        end

        it 'returns a specific bad request error' do
          get api(endpoint, user), params: { scope: 'blobs', search: 'test', search_type: 'advanced' }

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to include('Advanced search is not available')
        end
      end
    end
  end
end
