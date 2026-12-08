# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Getting a collection of blobs', :zoekt_settings_enabled, :zoekt_cache_disabled,
  :clean_gitlab_redis_rate_limiting, :clean_gitlab_redis_cache, feature_category: :global_search do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, :public, :small_repo, group: group) }
  let(:fields) { all_graphql_fields_for(Types::Search::Blob::BlobSearchType, max_depth: 4) }
  let(:operation_name) { 'getBlobSearchQuery' }
  let(:arguments) do
    { search: 'test', group_id: "gid://gitlab/Group/#{group.id}", chunk_count: 3 }
  end

  let(:query) { graphql_query_for(:blobSearch, arguments, fields, operation_name) }

  context 'when zoekt is enabled for a group' do
    before_all do
      zoekt_ensure_project_indexed!(project)
    end

    it_behaves_like 'a working graphql query' do
      before do
        post_graphql(query, current_user: current_user)
      end
    end

    it_behaves_like 'search rate is limitable'

    describe 'validation for verify_repository_ref!' do
      let(:existing_project_id) { "gid://gitlab/Project/#{project.id}" }
      let(:non_existing_project_id) { "gid://gitlab/Project/#{non_existing_record_id}" }
      let(:default_ref) { project.default_branch }

      using RSpec::Parameterized::TableSyntax
      where(:ref, :p_id, :error) do
        nil               | ref(:existing_project_id)     | false
        ref(:default_ref) | ref(:existing_project_id)     | false
        'dummy'           | ref(:non_existing_project_id) | false
        'dummy'           | ref(:existing_project_id)     | true
        'dummy'           | nil                           | false
      end
      with_them do
        let(:query) { graphql_query_for(:blobSearch, { search: 'test', repository_ref: ref, project_id: p_id }) }
        before do
          post_graphql(query, current_user: current_user)
        end

        it 'raises exception with message Search is only allowed in project default branch when error is true' do
          if error
            expect_graphql_errors_to_include(/Search is only allowed in project default branch/)
          else
            expect_graphql_errors_to_be_empty
          end
        end
      end
    end

    context 'when global search is disabled for blobs' do
      before do
        stub_application_setting(global_search_code_enabled: false)
      end

      context 'when group_id and project_id not passed' do
        let(:query) { graphql_query_for(:blobSearch, { search: 'test' }) }

        it 'raises error Global search is not enabled for this scope' do
          post_graphql(query, current_user: current_user)
          expect_graphql_errors_to_include(/Global search is not enabled for this scope/)
        end
      end
    end

    context 'when search term is invalid' do
      let(:query) do
        graphql_query_for(:blobSearch, { search: '*', group_id: "gid://gitlab/Group/#{group.id}", regex: true })
      end

      it 'raises error parsing regexp: missing argument to repetition operator' do
        post_graphql(query, current_user: current_user)
        expect_graphql_errors_to_include(%r{error parsing regexp: missing argument to repetition operator: `*`})
      end
    end

    context 'when operation_name is getBlobSearchCountQuery' do
      let(:operation_name) { 'getBlobSearchCountQuery' }
      let(:fields) { 'matchCount' }

      it 'does not call search_objects on search_service' do
        expect_next_instance_of(SearchService) do |instance|
          expect(instance).not_to receive(:search_objects)
        end
        post_graphql(query, current_user: current_user)
        expect(graphql_data_at(:blobSearch)).to eq({ 'matchCount' => 1 })
      end

      it 'skips the duration histogram observation for a count-only operation' do
        expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_apdex).with(
          elapsed: a_kind_of(Numeric),
          search_scope: 'blobs',
          search_type: 'zoekt',
          search_level: 'group',
          observe_duration: false
        )

        post_graphql(query, current_user: current_user)
      end

      # A sidebar badge fetch, not a user search - should not count toward relevancy.
      it 'does not record the relevancy counter for a count-only operation' do
        expect(Gitlab::Metrics::GlobalSearchRelevancyCounters).not_to receive(:record_search)

        post_graphql(query, current_user: current_user)
      end

      it 'does not emit perform_search for a count-only operation' do
        expect { post_graphql(query, current_user: current_user) }
          .to not_trigger_internal_events('perform_search')
          .and not_increment_usage_metrics('counts.count_total_zoekt_searches')
      end
    end

    it 'returns the correct fields', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_data_at(:blobSearch, :durationS)).to be_present
      expect(graphql_data_at(:blobSearch, :fileCount)).to eq(1)
      expect(graphql_data_at(:blobSearch, :matchCount)).to eq(1)
      expect(graphql_data_at(:blobSearch, :perPage)).to eq(20)
      expect(graphql_data_at(:blobSearch, :searchType)).to eq('ZOEKT')
      expect(graphql_data_at(:blobSearch, :searchLevel)).to eq('GROUP')

      expected_file = {
        'path' => 'test.txt',
        'fileUrl' => "http://localhost/#{project.full_path}/-/blob/master/test.txt",
        'blameUrl' => "http://localhost/#{project.full_path}/-/blame/master/test.txt",
        'matchCountTotal' => 1,
        'matchCount' => 1,
        'projectPath' => project.full_path,
        'language' => 'Text',
        'chunks' => [
          {
            'lines' => [
              { 'highlights' => [[0, 3]], 'lineNumber' => 1, 'text' => 'test' },
              { 'highlights' => nil, 'lineNumber' => 2, 'text' => '' }
            ],
            'matchCountInChunk' => 1
          }
        ]
      }
      expect(graphql_data_at(:blobSearch, :files).first).to eq(expected_file)
    end

    it 'increments the custom search sli apdex' do
      expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_apdex).with(
        elapsed: a_kind_of(Numeric),
        search_scope: 'blobs',
        search_type: 'zoekt',
        search_level: 'group',
        observe_duration: true
      )

      post_graphql(query, current_user: current_user)
    end

    # gitlab_sli_global_search_* is an ErrorRate SLI whose denominator only advances when
    # record_error_rate is called at all, so a success that records nothing would leave this
    # population's error ratio a constant 100%.
    it 'increments the custom search sli error rate denominator with error false' do
      expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_error_rate).with(
        error: false,
        search_scope: 'blobs',
        search_type: 'zoekt',
        search_level: 'group'
      )

      post_graphql(query, current_user: current_user)
    end

    it 'advances gitlab_sli_global_search_total on success' do
      expect(Gitlab::Metrics::Sli::ErrorRate[:global_search]).to receive(:increment).with(
        labels: a_hash_including(search_scope: 'blobs', search_type: 'zoekt', search_level: 'group'),
        error: false
      )

      post_graphql(query, current_user: current_user)
    end

    # Omitting excludeForks gets the argument default, true, which the resolver can't tell from a
    # checked box. The web UI always sends the argument, false unless the box is checked.
    it 'emits perform_search and counts it once as a Zoekt search' do
      expect { post_graphql(query, current_user: current_user) }
        .to trigger_internal_events('perform_search').with(
          user: current_user,
          category: 'Resolvers::Search::Blob::BlobSearchResolver',
          additional_properties: {
            label: 'blobs', search_type: 'zoekt', search_level: 'group', value: 1,
            filters: 'exclude_forks=true', operators: 'none'
          }
        )
        .and increment_usage_metrics(
          'counts.count_total_zoekt_searches',
          'counts.count_total_zoekt_searches_weekly',
          'counts.count_total_zoekt_searches_monthly'
        )
    end

    context 'when a later page is requested' do
      let(:arguments) { { search: 'test', group_id: "gid://gitlab/Group/#{group.id}", chunk_count: 3, page: 2 } }

      it 'records the requested page in the value slot' do
        expect { post_graphql(query, current_user: current_user) }
          .to trigger_internal_events('perform_search').with(
            user: current_user,
            category: 'Resolvers::Search::Blob::BlobSearchResolver',
            additional_properties: {
              label: 'blobs', search_type: 'zoekt', search_level: 'group', value: 2,
              filters: 'exclude_forks=true', operators: 'none'
            }
          )
      end
    end

    context 'when filters and search syntax are used' do
      let(:arguments) do
        {
          search: 'test -spec file:rb', group_id: "gid://gitlab/Group/#{group.id}", chunk_count: 3,
          regex: true, include_archived: true, language: ['Ruby'], exclude_forks: false
        }
      end

      it 'records the filters that differ from the web UI defaults and the operator classes' do
        expect { post_graphql(query, current_user: current_user) }
          .to trigger_internal_events('perform_search').with(
            user: current_user,
            category: 'Resolvers::Search::Blob::BlobSearchResolver',
            additional_properties: {
              label: 'blobs', search_type: 'zoekt', search_level: 'group', value: 1,
              filters: 'include_archived=true,language,regex=true', operators: 'exclude,file_filter'
            }
          )
      end
    end

    describe 'merging search-as-you-type requests' do
      using RSpec::Parameterized::TableSyntax

      let_it_be(:other_user) { create(:user) }

      let(:typing_run_key) { "search:blob_search:typing_run:#{current_user.id}" }
      let(:typing_run_gap) { Resolvers::Search::Blob::BlobSearchResolver::TYPING_RUN_GAP }

      let(:default_properties) do
        { label: 'blobs', search_type: 'zoekt', search_level: 'group', value: 1, filters: 'exclude_forks=true',
          operators: 'none' }
      end

      def search(term, user: current_user, **extra)
        # The web UI calls GraphQL with the session. `post_graphql` with a user would add a token.
        sign_in(user)
        post_graphql(graphql_query_for(:blobSearch, arguments.merge(search: term, **extra), fields, operation_name))
        expect_graphql_errors_to_be_empty
      end

      def perform_search_event(user: current_user, **properties)
        trigger_internal_events('perform_search').with(
          user: user,
          category: 'Resolvers::Search::Blob::BlobSearchResolver',
          additional_properties: default_properties.merge(properties)
        )
      end

      before do
        search('tes')
      end

      it 'records no event for a request that differs only in the search term' do
        expect { search('test') }.to not_trigger_internal_events('perform_search')
      end

      it 'extends the run with each request' do
        travel(1.5.seconds)
        search('test')
        travel(1.5.seconds)

        expect { search('test1') }.to not_trigger_internal_events('perform_search')
      end

      it 'records no event for a request whose search outlasts the run gap' do
        allow_next_instance_of(SearchService) do |service|
          allow(service).to receive(:search_results).and_wrap_original do |original|
            travel(typing_run_gap + 1.second)
            original.call
          end
        end

        expect { search('test') }.to not_trigger_internal_events('perform_search')
      end

      it 'records an event for a request that starts after the run gap' do
        travel(typing_run_gap + 1.second)

        expect { search('test') }.to perform_search_event
      end

      it 'records an event once the run key has expired' do
        Gitlab::Redis::Cache.with { |redis| redis.del(typing_run_key) }

        expect { search('test') }.to perform_search_event
      end

      where(:case_name, :term, :extra, :properties) do
        'a filter change'  | 'tes'         | { language: ['Ruby'] } | { filters: 'exclude_forks=true,language' }
        'a page change'    | 'tes'         | { page: 2 }            | { value: 2 }
        'a typed operator' | 'tes file:rb' | {}                     | { operators: 'file_filter' }
      end

      with_them do
        it 'records an event' do
          expect { search(term, **extra) }.to perform_search_event(**properties)
        end
      end

      it "records an event for another user's first request" do
        expect { search('test', user: other_user) }.to perform_search_event(user: other_user)
      end

      it 'records an event for a request made with a token' do
        query = graphql_query_for(:blobSearch, arguments.merge(search: 'test'), fields, operation_name)

        expect { post_graphql(query, current_user: current_user) }.to perform_search_event
      end

      context 'when Redis is unavailable' do
        before do
          allow(Gitlab::Redis::Compat).to receive(:set_get).and_call_original
          allow(Gitlab::Redis::Compat).to receive(:set_get).with(anything, typing_run_key, any_args)
            .and_raise(::Redis::CannotConnectError)
        end

        it 'records the event and reports the error' do
          expect(Gitlab::ErrorTracking)
            .to receive(:track_and_raise_for_dev_exception).with(instance_of(::Redis::CannotConnectError))

          expect { search('test') }.to perform_search_event
        end
      end

      context 'when checking the run raises an unexpected error' do
        before do
          allow(Gitlab::Json).to receive(:dump).and_call_original
          allow(Gitlab::Json).to receive(:dump).with(hash_including(:params, :properties)).and_raise(TypeError)
        end

        it 'records the event and reports the error' do
          expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception).with(instance_of(TypeError))

          expect { search('test') }.to perform_search_event
        end
      end

      context 'when blob_search_merge_typing_search_events is disabled' do
        before do
          stub_feature_flags(blob_search_merge_typing_search_events: false)
        end

        it 'records an event for every request' do
          expect { search('test') }.to perform_search_event
        end
      end
    end

    # SearchController#show never calls haml_search_results for this request shape
    # (multi_match?), so this resolver is the only place the counter can be recorded.
    it 'records the relevancy counter for zoekt multi-match blob search' do
      expect(Gitlab::Metrics::GlobalSearchRelevancyCounters).to receive(:record_search).with(
        search_type: 'zoekt',
        scope: 'blobs',
        zero_results: false,
        source: 'graphql'
      )

      post_graphql(query, current_user: current_user)
    end

    context 'when the search returns no results' do
      let(:query) { graphql_query_for(:blobSearch, { search: 'not', group_id: "gid://gitlab/Group/#{group.id}" }) }

      it 'records the relevancy counter with zero_results true' do
        expect(Gitlab::Metrics::GlobalSearchRelevancyCounters).to receive(:record_search).with(
          search_type: 'zoekt',
          scope: 'blobs',
          zero_results: true,
          source: 'graphql'
        )

        post_graphql(query, current_user: current_user)
      end
    end

    context 'when the search results fail' do
      context 'when error is not an internal server error' do
        it 'increments the error rate denominator but not the numerator' do
          results_double = instance_double(
            Search::Zoekt::SearchResults,
            blobs_count: 0,
            failed?: true,
            error: 'hello error',
            error_type: nil,
            server_error?: false
          )

          service_double = instance_double(
            SearchService,
            level: 'group',
            scope: 'blobs',
            search_type: 'zoekt',
            search_results: results_double,
            search_objects: []
          )

          allow(SearchService).to receive(:new).and_return(service_double)

          expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_error_rate).with(
            error: false,
            search_scope: 'blobs',
            search_type: 'zoekt',
            search_level: 'group'
          )

          post_graphql(query, current_user: current_user)
        end
      end

      context 'when the benchmark block raises' do
        it 'records an error, because no result was produced', :aggregate_failures do
          service_double = instance_double(
            SearchService,
            level: 'group',
            scope: 'blobs',
            search_type: 'zoekt'
          )
          allow(service_double).to receive(:search_objects).and_raise(
            Search::Zoekt::Errors::ClientConnectionError, 'boom'
          )

          allow(SearchService).to receive(:new).and_return(service_double)

          expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_error_rate).with(
            error: true,
            search_scope: 'blobs',
            search_type: 'zoekt',
            search_level: 'group'
          )
          expect(Gitlab::Metrics::GlobalSearchSlis).not_to receive(:record_apdex)

          post_graphql(query, current_user: current_user)
        end
      end

      context 'when error is an internal server error' do
        context 'when the error_type is not present' do
          it 'increments the custom search sli error rate with error true and set error_type as nil' do
            results_double = instance_double(
              Search::Zoekt::SearchResults,
              blobs_count: 0,
              failed?: true,
              error: 'hello error',
              error_type: nil,
              server_error?: true
            )
            service_double = instance_double(
              SearchService,
              level: 'group',
              scope: 'blobs',
              search_type: 'zoekt',
              search_results: results_double,
              search_objects: []
            )

            allow(SearchService).to receive(:new).and_return(service_double)

            expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_error_rate).with(
              error: true,
              search_scope: 'blobs',
              search_type: 'zoekt',
              search_level: 'group'
            )

            post_graphql(query, current_user: current_user)

            expect(graphql_errors[0]['extensions']['error_type']).to be_nil
          end
        end

        context 'when the error_type is present' do
          it 'increments the search sli error rate with error true and set error_type as ClientConnectionError' do
            results_double = instance_double(
              Search::Zoekt::SearchResults,
              blobs_count: 0,
              failed?: true,
              error: 'hello error',
              error_type: Search::Zoekt::Errors::ClientConnectionError,
              server_error?: true
            )
            service_double = instance_double(
              SearchService,
              level: 'group',
              scope: 'blobs',
              search_type: 'zoekt',
              search_results: results_double,
              search_objects: []
            )

            allow(SearchService).to receive(:new).and_return(service_double)

            expect(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_error_rate).with(
              error: true,
              search_scope: 'blobs',
              search_type: 'zoekt',
              search_level: 'group'
            )

            post_graphql(query, current_user: current_user)

            expect(graphql_errors[0]['extensions']['error_type']).to eq('ClientConnectionError')
          end
        end
      end
    end

    # record_error_rate now runs from an ensure on every request, so a raise inside it would
    # propagate out of the ensure and replace the exception already in flight.
    context 'when recording the SLI itself raises' do
      let(:sli_error) { RuntimeError.new('labels mismatch') }

      before do
        allow(Gitlab::Metrics::GlobalSearchSlis).to receive(:record_error_rate).and_raise(sli_error)
        allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it 'still surfaces the original user-facing error', :aggregate_failures do
        results_double = instance_double(
          Search::Zoekt::SearchResults,
          blobs_count: 0,
          failed?: true,
          error: 'hello error',
          error_type: nil,
          server_error?: false
        )
        service_double = instance_double(
          SearchService,
          level: 'group',
          scope: 'blobs',
          search_type: 'zoekt',
          search_results: results_double,
          search_objects: []
        )

        allow(SearchService).to receive(:new).and_return(service_double)

        post_graphql(query, current_user: current_user)

        expect_graphql_errors_to_include(/hello error/)
        expect(Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception).with(sli_error)
      end

      it 'does not turn a successful search into an error', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect_graphql_errors_to_be_empty
        expect(Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception).with(sli_error)
      end
    end

    context 'when project is archived' do
      RSpec.shared_examples 'does not return archived projects' do
        it 'archived projects are not included in the response' do
          post_graphql(query, current_user: current_user)
          expect(graphql_data_at(:blobSearch, :files).pluck('projectPath')).not_to include(archived_project.full_path)
        end
      end

      RSpec.shared_examples 'returns archived projects' do
        it 'archived projects are included in the response' do
          post_graphql(query, current_user: current_user)
          expect(graphql_data_at(:blobSearch, :files).pluck('projectPath')).to include(archived_project.full_path)
        end
      end

      let_it_be(:archived_project) { create(:project, :public, :archived, :small_repo, group: group) }

      before_all do
        zoekt_ensure_project_indexed!(archived_project)
      end

      it_behaves_like 'does not return archived projects'

      context 'when include_archived is true' do
        let(:arguments) { { search: 'test', group_id: "gid://gitlab/Group/#{group.id}", include_archived: true } }

        it_behaves_like 'returns archived projects'
      end

      context 'when include_archived is false' do
        let(:arguments) { { search: 'test', group_id: "gid://gitlab/Group/#{group.id}", include_archived: false } }

        it_behaves_like 'does not return archived projects'
      end
    end

    describe 'fork filtering' do
      include ProjectForksHelper

      let_it_be(:group2) { create(:group, :public) }
      let_it_be(:forked_project) { fork_project(project, nil, repository: true, namespace: group2) }
      let(:arguments) { { search: 'test', group_id: "gid://gitlab/Group/#{group2.id}" } }

      before_all do
        zoekt_ensure_project_indexed!(forked_project)
      end

      it 'does not return forked projects by default' do
        post_graphql(query, current_user: current_user)
        expect(graphql_data_at(:blobSearch, :fileCount)).to eq(0)
        expect(graphql_data_at(:blobSearch, :files)).to be_empty
      end

      context 'when exclude_forks is false' do
        let(:arguments) { { search: 'test', group_id: "gid://gitlab/Group/#{group2.id}", exclude_forks: false } }

        it 'returns forked projects' do
          post_graphql(query, current_user: current_user)
          expect(graphql_data_at(:blobSearch, :fileCount)).to be > 0
          expect(graphql_data_at(:blobSearch, :files)).not_to be_empty
        end
      end

      context 'when exclude_forks is true' do
        let(:arguments) { { search: 'test', group_id: "gid://gitlab/Group/#{group2.id}", exclude_forks: true } }

        it 'does not return forked projects' do
          post_graphql(query, current_user: current_user)
          expect(graphql_data_at(:blobSearch, :fileCount)).to eq(0)
          expect(graphql_data_at(:blobSearch, :files)).to be_empty
        end
      end
    end

    describe 'language filtering' do
      let(:arguments) do
        {
          search: 'test',
          group_id: "gid://gitlab/Group/#{group.id}",
          language: ['Go']
        }
      end

      it 'accepts the language argument and forwards it into SearchService params' do
        expect(SearchService).to receive(:new).with(current_user, a_hash_including(language: ['Go'])).and_call_original

        post_graphql(query, current_user: current_user)
      end
    end

    context 'when search term is abusive' do
      let(:query) { graphql_query_for(:blobSearch, { search: 'not', group_id: "gid://gitlab/Group/#{group.id}" }) }

      it 'returns empty results' do
        post_graphql(query, current_user: current_user)
        expect(graphql_data_at(:blobSearch))
          .to include('fileCount', 'matchCount', 'perPage', 'searchLevel', 'searchType')
        expect(graphql_data_at(:blobSearch, :fileCount)).to be(0)
        expect(graphql_data_at(:blobSearch, :matchCount)).to be(0)
      end
    end

    describe 'granular token authorization' do
      let_it_be(:private_group) { create(:group, :private, developers: current_user) }
      let_it_be(:private_project) { create(:project, :private, :small_repo, group: private_group) }

      let(:user) { current_user }
      let(:boundary_object) { private_project }
      let(:arguments) { { search: 'test', project_id: global_id_of(private_project) } }
      let(:fields) { 'fileCount files { projectPath chunks { matchCountInChunk lines { text } } }' }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      before_all do
        zoekt_ensure_project_indexed!(private_project)
      end

      before do
        stub_licensed_features(zoekt_code_search: true)
      end

      context 'when searching a project' do
        it_behaves_like 'authorizing granular token permissions for GraphQL', :use_global_search
      end

      context 'when searching a public project' do
        let(:boundary_object) { project }
        let(:arguments) { { search: 'test', project_id: global_id_of(project) } }

        it_behaves_like 'authorizing granular token permissions for GraphQL', :use_global_search
      end

      context 'when searching a group' do
        let(:boundary_object) { private_group }
        let(:arguments) { { search: 'test', group_id: global_id_of(private_group) } }

        it_behaves_like 'authorizing granular token permissions for GraphQL', :use_global_search
      end

      context 'when searching the instance' do
        let(:boundary_object) { :user }
        let(:arguments) { { search: 'test' } }

        it_behaves_like 'authorizing granular token permissions for GraphQL', :use_global_search
      end

      context 'when querying the files' do
        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          :use_global_search do
          let(:skipped_data_path) { [:blob_search, :files, 0, :project_path] }
        end
      end

      context 'when querying the chunks of a file' do
        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          :use_global_search do
          let(:skipped_data_path) { [:blob_search, :files, 0, :chunks, 0, :match_count_in_chunk] }
        end
      end

      context 'when querying the lines of a chunk' do
        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          :use_global_search do
          let(:skipped_data_path) { [:blob_search, :files, 0, :chunks, 0, :lines, 0, :text] }
        end
      end

      context 'when the search can leave the boundary of the token' do
        let_it_be(:subgroup) { create(:group, :private, parent: private_group) }
        let_it_be(:unreadable_group) { create(:group, :private) }
        let_it_be(:unreadable_project) { create(:project, :private) }

        let(:arguments) do
          { search: 'test', project_id: project_argument && global_id_of(project_argument),
            group_id: group_argument && global_id_of(group_argument) }.compact
        end

        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
            permissions: :use_global_search)
        end

        using RSpec::Parameterized::TableSyntax

        where(:boundary_object, :project_argument, :group_argument) do
          ref(:private_group)      | ref(:project)            | ref(:private_group)
          ref(:private_project)    | ref(:private_project)    | ref(:subgroup)
          ref(:unreadable_project) | ref(:unreadable_project) | nil
          ref(:unreadable_project) | ref(:unreadable_project) | ref(:private_group)
          ref(:unreadable_group)   | nil                      | ref(:unreadable_group)
        end

        with_them do
          it 'returns an error instead of the results', :aggregate_failures do
            request

            expect_graphql_errors_to_include(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
            expect(graphql_data_at(:blob_search)).to be_nil
          end
        end
      end

      context 'when the project belongs to the group' do
        let(:arguments) do
          { search: 'test', project_id: global_id_of(private_project), group_id: global_id_of(private_group) }
        end

        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(private_group),
            permissions: :use_global_search)
        end

        it 'returns the results of the project', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:blob_search, :files, :project_path)).to eq([private_project.full_path])
        end
      end
    end
  end

  context 'when zoekt is disabled for a group' do
    it 'raises error Zoekt search is not available for this request' do
      post_graphql(query, current_user: current_user)
      expect_graphql_errors_to_include(/Zoekt search is not available for this request/)
    end
  end
end
