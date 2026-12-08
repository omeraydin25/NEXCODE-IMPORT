# frozen_string_literal: true

require 'spec_helper'
require 'mime/types'

RSpec.describe API::Commits, feature_category: :source_code_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user, path: 'my.project') }
  let_it_be(:developer) { create(:user, developer_of: project) }

  let(:project_id) { project.id }
  let(:current_user) { nil }
  let(:group) { create(:group, :public) }
  let(:inherited_guest) { create(:user, guest_of: group) }

  before do
    project.add_maintainer(user)
  end

  describe 'GET /projects/:id/repository/commits' do
    let(:route) { "/projects/#{project_id}/repository/commits" }

    context 'with rate limiting', :freeze_time, :clean_gitlab_redis_rate_limiting do
      let(:future_since) { 1.year.from_now.iso8601 }

      it 'rejects a client that used up the limit before listing commits' do
        stub_application_setting(project_repository_commits_api_limit: 3)

        2.times do
          get api(route, user), params: { with_stats: true, per_page: 2 }

          expect(response).to have_gitlab_http_status(:ok)
        end

        expect(Gitlab::Git::Commit).not_to receive(:where)

        get api(route, user), params: { with_stats: true, per_page: 2 }

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(response.headers).to include(
          'Retry-After' => Gitlab::ApplicationRateLimiter.period_for(:project_repository_commits_api),
          'RateLimit-Name' => 'project_repository_commits_api'
        )
      end

      it 'serves a page larger than the limit, then rejects the client' do
        stub_application_setting(project_repository_commits_api_limit: 1)

        get api(route, user), params: { with_stats: true, per_page: 2 }
        expect(response).to have_gitlab_http_status(:ok)

        get api(route, user), params: { with_stats: true, per_page: 2 }
        expect(response).to have_gitlab_http_status(:too_many_requests)
      end

      it 'serves an all=true request that costs more than the limit from an empty counter' do
        stub_application_setting(project_repository_commits_api_limit: 1)

        get api(route, user), params: { all: true, with_stats: true, per_page: 5 }

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'counts an all=true request whose commit listing fails' do
        stub_application_setting(project_repository_commits_api_limit: 3)
        allow(Gitlab::Git::Commit).to receive(:where).and_raise(Gitlab::Git::CommandTimedOut)

        get api(route, user), params: { all: true }
        expect(response).to have_gitlab_http_status(:internal_server_error)

        get api(route, user), params: { all: true }
        expect(response).to have_gitlab_http_status(:too_many_requests)
      end

      it 'does not charge with_stats requests that return an empty page' do
        stub_application_setting(project_repository_commits_api_limit: 1)

        3.times do
          get api(route, user), params: { with_stats: true, since: future_since }

          expect(response).to have_gitlab_http_status(:ok)
        end
      end

      it 'rate limits unauthenticated all=true requests by IP address' do
        stub_application_setting(project_repository_commits_api_limit: 3)
        public_project = create(:project, :public, :repository)
        public_route = "/projects/#{public_project.id}/repository/commits"

        get api(public_route), params: { all: true }
        expect(response).to have_gitlab_http_status(:ok)

        get api(public_route), params: { all: true }
        expect(response).to have_gitlab_http_status(:too_many_requests)
      end

      it 'rate limits unauthenticated with_stats=true requests by IP address' do
        stub_application_setting(project_repository_commits_api_limit: 1)
        public_project = create(:project, :public, :repository)
        public_route = "/projects/#{public_project.id}/repository/commits"

        get api(public_route), params: { with_stats: true, per_page: 2 }
        expect(response).to have_gitlab_http_status(:ok)

        get api(public_route), params: { with_stats: true, per_page: 2 }
        expect(response).to have_gitlab_http_status(:too_many_requests)
      end

      it 'rate limits all=true requests that return an empty page' do
        stub_application_setting(project_repository_commits_api_limit: 3)

        get api(route, user), params: { all: true, with_stats: true, since: future_since }
        expect(response).to have_gitlab_http_status(:ok)

        get api(route, user), params: { all: true, with_stats: true, since: future_since }
        expect(response).to have_gitlab_http_status(:too_many_requests)
      end

      it 'tracks the limit separately for each user' do
        stub_application_setting(project_repository_commits_api_limit: 1)

        2.times { get api(route, user), params: { with_stats: true, per_page: 1 } }
        get api(route, user), params: { with_stats: true, per_page: 1 }
        expect(response).to have_gitlab_http_status(:too_many_requests)

        get api(route, developer), params: { with_stats: true, per_page: 1 }
        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'when inspecting the charged cost' do
        using RSpec::Parameterized::TableSyntax

        let(:charged_costs) { [] }

        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(:project_repository_commits_api, any_args) do |_key, **kwargs|
            charged_costs << kwargs[:cost] unless kwargs[:peek]
            false
          end
        end

        where(:request_params, :expected_costs) do
          { with_stats: true, per_page: 1 }                         | [1]
          { with_stats: true, per_page: 2 }                         | [2]
          { with_stats: true, since: :future }                      | [0]
          { with_stats: true, pagination: 'keyset', per_page: 2 }   | [2]
          { with_stats: true, all: true, per_page: 5 }              | [3, 5]
          { all: true }                                             | [3]
        end

        with_them do
          it 'charges the expected costs' do
            params = request_params.transform_values { |v| v == :future ? 1.year.from_now.iso8601 : v }

            get api(route, user), params: params

            expect(response).to have_gitlab_http_status(:ok)
            expect(charged_costs).to eq(expected_costs)
          end
        end
      end

      context 'when the rate limit is reached' do
        before do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
            .with(:project_repository_commits_api, any_args).and_return(true)
        end

        it 'rate limits all=true requests' do
          get api(route, user), params: { all: true }

          expect(response).to have_gitlab_http_status(:too_many_requests)
        end

        it 'does not rate limit requests without with_stats or all' do
          get api(route, user)

          expect(response).to have_gitlab_http_status(:ok)
          expect(Gitlab::ApplicationRateLimiter)
            .not_to have_received(:throttled?).with(:project_repository_commits_api, any_args)
        end

        it 'does not rate limit requests with falsy with_stats and all' do
          get api(route, user), params: { with_stats: false, all: false }

          expect(response).to have_gitlab_http_status(:ok)
          expect(Gitlab::ApplicationRateLimiter)
            .not_to have_received(:throttled?).with(:project_repository_commits_api, any_args)
        end

        context 'when the rate_limit_project_repository_commits_api feature flag is disabled' do
          before do
            stub_feature_flags(rate_limit_project_repository_commits_api: false)
          end

          it 'does not rate limit the request' do
            get api(route, user), params: { with_stats: true, all: true }

            expect(response).to have_gitlab_http_status(:ok)
            expect(Gitlab::ApplicationRateLimiter)
              .not_to have_received(:throttled?).with(:project_repository_commits_api, any_args)
          end
        end
      end
    end

    shared_examples_for 'project commits' do |schema: 'public_api/v4/commits'|
      it "returns project commits" do
        commit = project.repository.commit

        get api(route, current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to match_response_schema(schema)
        expect(json_response.first['id']).to eq(commit.id)
        expect(json_response.first['committer_name']).to eq(commit.committer_name)
        expect(json_response.first['committer_email']).to eq(commit.committer_email)
      end

      it 'include correct pagination headers' do
        get api(route, current_user)

        expect(response).to include_limited_pagination_headers
      end

      describe "commit trailers" do
        it "doesn't include the commit trailers by default" do
          get api(route, current_user), params: { page: 2 }

          commit_with_trailers = json_response.find { |c| c["trailers"].any? }

          expect(commit_with_trailers).to be_nil
          expect(json_response.first["trailers"]).to eq({})
        end

        it "does include the commit trailers when specified in the params" do
          # Test repo commits with trailers are further down the list, so use a
          # higher page number.
          get api(route, current_user), params: { page: 2, trailers: true }

          commit_with_trailers = json_response.find { |c| c["trailers"].any? }

          expect(commit_with_trailers["trailers"]).to be_a(Hash)
          expect(commit_with_trailers["extended_trailers"]).to be_a(Hash)
          expect(commit_with_trailers["trailers"].size).to be > 0
          expect(commit_with_trailers["extended_trailers"].size).to be > 0
        end
      end
    end

    context 'when unauthenticated', 'and project is public' do
      let_it_be(:project) { create(:project, :public, :repository) }

      it_behaves_like 'project commits'
    end

    context 'when unauthenticated', 'and project is private' do
      it_behaves_like '404 response' do
        let(:request) { get api(route) }
        let(:message) { '404 Project Not Found' }
      end
    end

    context 'when authenticated' do
      context 'when user is a direct project member' do
        context 'and user is a maintainer' do
          let(:current_user) { user }

          it_behaves_like 'project commits'

          it_behaves_like 'authorizing granular token permissions', :read_commit do
            let(:boundary_object) { project }
            let(:request) do
              get api(route, personal_access_token: pat)
            end
          end

          context 'when repository does not have commits' do
            let_it_be(:project) { create(:project, :empty_repo) }

            it 'returns an empty array' do
              get api("/projects/#{project_id}/repository/commits", user)

              expect(json_response).to eq([])
            end
          end

          context "since optional parameter" do
            it "returns project commits since provided parameter" do
              commits = project.repository.commits("master", limit: 2)
              after = commits.second.created_at

              get api("/projects/#{project_id}/repository/commits?since=#{after.utc.iso8601}", user)

              expect(json_response.size).to eq 2
              expect(json_response.first["id"]).to eq(commits.first.id)
              expect(json_response.second["id"]).to eq(commits.second.id)
            end

            it 'include correct pagination headers' do
              commits = project.repository.commits("master", limit: 2)
              after = commits.second.created_at

              get api("/projects/#{project_id}/repository/commits?since=#{after.utc.iso8601}", user)

              expect(response).to include_limited_pagination_headers
              expect(response.headers['X-Page']).to eql('1')
            end
          end

          context "until optional parameter" do
            it "returns project commits until provided parameter" do
              commits = project.repository.commits("master", limit: 20)
              before = commits.second.created_at

              get api("/projects/#{project_id}/repository/commits?until=#{before.utc.iso8601}", user)

              if commits.size == 20
                expect(json_response.size).to eq(20)
              else
                expect(json_response.size).to eq(commits.size - 1)
              end

              expect(json_response.first["id"]).to eq(commits.second.id)
              expect(json_response.second["id"]).to eq(commits.third.id)
            end

            it 'include correct pagination headers' do
              commits = project.repository.commits("master", limit: 2)
              before = commits.second.created_at

              get api("/projects/#{project_id}/repository/commits?until=#{before.utc.iso8601}", user)

              expect(response).to include_limited_pagination_headers
              expect(response.headers['X-Page']).to eql('1')
            end
          end

          context "invalid xmlschema date parameters" do
            it "returns an invalid parameter error message" do
              get api("/projects/#{project_id}/repository/commits?since=invalid-date", user)

              expect(response).to have_gitlab_http_status(:bad_request)
              expect(json_response['error']).to eq('since is invalid')
            end
          end

          context "with empty ref_name parameter" do
            let(:route) { "/projects/#{project_id}/repository/commits?ref_name=" }

            it_behaves_like 'project commits'
          end

          context 'with a range of refs' do
            let(:route) { "/projects/#{project_id}/repository/commits?ref_name=#{Gitlab::Git::SHA1_EMPTY_TREE_ID}..HEAD" }

            it_behaves_like 'project commits'
          end

          context 'with HEAD' do
            let(:route) { "/projects/#{project_id}/repository/commits?ref_name=HEAD" }

            it_behaves_like 'project commits'
          end

          context 'with incorrect ref_name parameter' do
            context 'when starts with -' do
              let(:route) { "/projects/#{project_id}/repository/commits?ref_name=-main" }

              it_behaves_like '400 response' do
                let(:request) { get api(route, user) }
                let(:message) { 'ref_name is invalid' }
              end
            end

            context 'when includes a whitespace' do
              let(:route) { "/projects/#{project_id}/repository/commits?ref_name=main branch" }

              it_behaves_like '400 response' do
                let(:request) { get api(route, user) }
                let(:message) { 'ref_name is invalid' }
              end
            end
          end

          context 'with author parameter' do
            let(:params) { { author: 'Zaporozhets' } }

            it 'returns only this author commits' do
              get api(route, user), params: params

              expect(response).to have_gitlab_http_status(:ok)

              author_names = json_response.map { |commit| commit['author_name'] }.uniq

              expect(author_names).to contain_exactly('Dmitriy Zaporozhets')
            end

            context 'when author is missing' do
              let(:params) { { author: '' } }

              it 'returns all commits' do
                get api(route, user), params: params

                expect(response).to have_gitlab_http_status(:ok)
                expect(json_response.count).to eq(20)
              end
            end

            context 'when author does not exists' do
              let(:params) { { author: 'does not exist' } }

              it 'returns an empty list' do
                get api(route, user), params: params

                expect(response).to have_gitlab_http_status(:ok)
                expect(json_response).to eq([])
              end
            end
          end

          context 'when repository does not exist' do
            let(:project) { create(:project, creator: user, path: 'my.project') }

            it_behaves_like '404 response' do
              let(:request) { get api(route, current_user) }
              let(:message) { '404 Repository Not Found' }
            end
          end

          context "path optional parameter" do
            it "returns current directory commits when provided path parameter is '.'" do
              path = '.'

              get api("/projects/#{project_id}/repository/commits?path=#{path}", user)

              expect(json_response.size).to eq(20)
              expect(json_response.first["id"]).to eq("498214de67004b1da3d820901307bed2a68a8ef6")
              expect(response).to include_limited_pagination_headers
            end

            it "returns default project commits when provided path parameter is '/'" do
              path = '/'

              get api("/projects/#{project_id}/repository/commits?path=#{path}", user)

              expect(json_response.size).to eq(20)
              expect(json_response.first["id"]).to eq("b83d6e391c22777fca1ed3012fce84f633d7fed0")
              expect(response).to include_limited_pagination_headers
            end

            it "returns project commits matching provided path parameter that starts with '/'" do
              path = '/files/ruby/popen.rb'

              get api("/projects/#{project_id}/repository/commits?path=#{path}", user)

              expect(json_response.size).to eq(3)
              expect(json_response.first["id"]).to eq("570e7b2abdd848b95f2f578043fc23bd6f6fd24d")
              expect(response).to include_limited_pagination_headers
            end

            it "returns project commits matching provided path parameter" do
              path = 'files/ruby/popen.rb'

              get api("/projects/#{project_id}/repository/commits?path=#{path}", user)

              expect(json_response.size).to eq(3)
              expect(json_response.first["id"]).to eq("570e7b2abdd848b95f2f578043fc23bd6f6fd24d")
              expect(response).to include_limited_pagination_headers
            end

            it 'include correct pagination headers' do
              path = 'files/ruby/popen.rb'

              get api("/projects/#{project_id}/repository/commits?path=#{path}", user)

              expect(response).to include_limited_pagination_headers
              expect(response.headers['X-Page']).to eql('1')
            end
          end

          context 'all optional parameter' do
            it 'returns all project commits' do
              expected_commit_ids = project.repository.commits(nil, all: true, limit: 50).map(&:id)

              get api("/projects/#{project_id}/repository/commits?all=true&per_page=50", user)

              commit_ids = json_response.map { |c| c['id'] }

              expect(response).to include_limited_pagination_headers
              expect(commit_ids).to eq(expected_commit_ids)
              expect(response.headers['X-Page']).to eql('1')
            end
          end

          context 'first_parent optional parameter' do
            it 'returns all first_parent commits' do
              expected_commit_ids = project.repository.commits(SeedRepo::Commit::ID, limit: 50, first_parent: true).map(&:id)

              get api("/projects/#{project_id}/repository/commits?per_page=50", user), params: { ref_name: SeedRepo::Commit::ID, first_parent: 'true' }

              commit_ids = json_response.map { |c| c['id'] }

              expect(response).to include_limited_pagination_headers
              expect(expected_commit_ids.size).to eq(12)
              expect(commit_ids).to eq(expected_commit_ids)
            end
          end

          context 'follow optional parameter' do
            let(:get_commits) { get api("/projects/#{project_id}/repository/commits", user), params: params }
            let(:params) { { path: path, follow: follow } }
            let(:path) { 'files/ruby/popen.rb' }

            context 'when follow is false' do
              let(:follow) { false }

              it 'passes follow: false to the repository' do
                expect_next_instance_of(Repository) do |repo|
                  expect(repo).to receive(:commits).with(
                    anything,
                    hash_including(follow: false, path: path)
                  ).and_call_original
                end

                get_commits

                expect(response).to have_gitlab_http_status(:ok)
              end
            end

            context 'when follow is true' do
              let(:follow) { true }

              it 'passes follow: true to the repository' do
                expect_next_instance_of(Repository) do |repo|
                  expect(repo).to receive(:commits).with(
                    anything,
                    hash_including(follow: true, path: path)
                  ).and_call_original
                end

                get_commits

                expect(response).to have_gitlab_http_status(:ok)
              end
            end

            context 'when follow is not set' do
              let(:params) { { path: path } }

              it 'passes follow: nil to the repository' do
                expect_next_instance_of(Repository) do |repo|
                  expect(repo).to receive(:commits).with(
                    anything,
                    hash_including(follow: nil, path: path)
                  ).and_call_original
                end

                get_commits

                expect(response).to have_gitlab_http_status(:ok)
              end
            end
          end

          context 'with_stats optional parameter' do
            let(:project) { create(:project, :public, :repository) }

            it_behaves_like 'project commits', schema: 'public_api/v4/commits_with_stats' do
              let(:route) { "/projects/#{project_id}/repository/commits?with_stats=true" }

              it 'include commits details' do
                commit = project.repository.commit
                get api(route, current_user)

                expect(json_response.first['stats']['additions']).to eq(commit.stats.additions)
                expect(json_response.first['stats']['deletions']).to eq(commit.stats.deletions)
                expect(json_response.first['stats']['total']).to eq(commit.stats.total)
              end
            end
          end

          context 'with_stats and the commits_api_find_commits_shortstat flag' do
            let(:route) { "/projects/#{project_id}/repository/commits?with_stats=true&per_page=5" }
            let(:where_options) { [] }
            let(:requested_shortstat) { where_options.pluck(:include_shortstat) }
            let(:commit_stats_ids) { [] }

            before do
              allow(Gitlab::Git::Commit).to receive(:where).and_wrap_original do |original, options|
                where_options << options.dup
                original.call(options)
              end

              allow(Gitlab::Git::CommitStats).to receive(:new).and_wrap_original do |original, repo, commit|
                commit_stats_ids << commit.id
                original.call(repo, commit)
              end
            end

            it 'returns the same stats with and without the flag' do
              stub_feature_flags(commits_api_find_commits_shortstat: false)
              get api(route, user)
              stats_without_flag = json_response.pluck('stats')

              stub_feature_flags(commits_api_find_commits_shortstat: true)
              get api(route, user)

              expect(stats_without_flag).to all(include('additions', 'deletions', 'total'))
              expect(json_response.pluck('stats')).to eq(stats_without_flag)
            end

            it 'asks Gitaly for the stats along with the commits when the flag is enabled' do
              get api(route, user)

              expect(where_options).to include(hash_including(include_shortstat: true))
            end

            it 'does not ask Gitaly for the stats when the flag is disabled' do
              stub_feature_flags(commits_api_find_commits_shortstat: false)

              get api(route, user)

              expect(response).to have_gitlab_http_status(:ok)
              expect(where_options).not_to be_empty
              expect(requested_shortstat).to all(be_falsey)
            end

            it 'does not ask Gitaly for the stats when with_stats is not set' do
              get api("/projects/#{project_id}/repository/commits?per_page=5", user)

              expect(response).to have_gitlab_http_status(:ok)
              expect(where_options).not_to be_empty
              expect(requested_shortstat).to all(be_falsey)
            end

            it 'keeps CommitStats when a path is given, because git then only counts that path' do
              get api("#{route}&path=files/ruby/popen.rb", user)

              expect(response).to have_gitlab_http_status(:ok)
              expect(where_options).not_to be_empty
              expect(requested_shortstat).to all(be_falsey)
              expect(json_response.pluck('stats')).to all(include('additions', 'deletions', 'total'))
              expect(commit_stats_ids).to match_array(json_response.pluck('id'))
            end

            it 'does not request CommitStats for non-merge commits when the flag is enabled' do
              get api(route, user)

              merge_ids = json_response.select { |commit| commit['parent_ids'].size > 1 }.pluck('id')

              expect(response).to have_gitlab_http_status(:ok)
              expect(commit_stats_ids - merge_ids).to be_empty
            end

            it 'requests CommitStats for every commit when the flag is disabled' do
              stub_feature_flags(commits_api_find_commits_shortstat: false)

              get api(route, user)

              expect(response).to have_gitlab_http_status(:ok)
              expect(commit_stats_ids).to match_array(json_response.pluck('id'))
            end
          end

          context 'with ref_name + path params' do
            let(:params) { { ref_name: ref_name, path: 'files/ruby/popen.rb' } }
            let(:ref_name) { 'master' }

            it 'returns project commits matching provided path parameter' do
              get api("/projects/#{project_id}/repository/commits", user), params: params

              expect(json_response.size).to eq(3)
              expect(json_response.first["id"]).to eq("570e7b2abdd848b95f2f578043fc23bd6f6fd24d")
              expect(response).to include_limited_pagination_headers
            end

            context 'when ref_name does not exist' do
              let(:ref_name) { 'does-not-exist' }

              it 'returns an empty response' do
                get api("/projects/#{project_id}/repository/commits", user), params: params

                expect(json_response).to eq([])
              end
            end
          end

          context 'with pagination params' do
            let(:page) { 1 }
            let(:per_page) { 5 }
            let(:ref_name) { 'master' }
            let(:request) do
              get api("/projects/#{project_id}/repository/commits?page=#{page}&per_page=#{per_page}&ref_name=#{ref_name}", user)
            end

            it 'returns correct headers' do
              request

              expect(response).to include_limited_pagination_headers
              expect(response.headers['Link']).to match(/page=1&.*per_page=5/)
              expect(response.headers['Link']).to match(/page=2&.*per_page=5/)
            end

            it 'does not include the last page link' do
              request

              expect(response.headers['Link']).not_to include("rel=\"last\"")
            end

            context 'viewing the first page' do
              it 'returns the first 5 commits' do
                request

                commit = project.repository.commit

                expect(json_response.size).to eq(per_page)
                expect(json_response.first['id']).to eq(commit.id)
                expect(response.headers['X-Page']).to eq('1')
              end
            end

            context 'viewing the third page' do
              let(:page) { 3 }

              it 'returns the third 5 commits' do
                request

                commit = project.repository.commits('HEAD', limit: per_page, offset: (page - 1) * per_page).first

                expect(json_response.size).to eq(per_page)
                expect(json_response.first['id']).to eq(commit.id)
                expect(response.headers['X-Page']).to eq('3')
              end
            end

            context 'when per_page is over 100' do
              let(:per_page) { 101 }

              it 'returns 100 commits (maximum)' do
                expect(Gitlab::Git::Commit).to receive(:where).with(
                  hash_including(ref: ref_name, limit: 100, offset: 0)
                )

                request
              end
            end

            context 'when pagination params are invalid' do
              let_it_be(:project) { create(:project, :repository) }

              using RSpec::Parameterized::TableSyntax

              where(:page, :per_page, :error_message) do
                0   | nil | 'page does not have a valid value'
                -1  | nil | 'page does not have a valid value'
                'a' | nil | 'page is invalid'
                nil | 0   | 'per_page does not have a valid value'
                nil | -1  | 'per_page does not have a valid value'
                nil | 'a' | 'per_page is invalid'
              end

              with_them do
                it 'returns 400 response' do
                  request

                  expect(response).to have_gitlab_http_status(:bad_request)
                  expect(json_response['error']).to eq(error_message)
                end
              end

              context 'when FF is off' do
                before do
                  stub_feature_flags(only_positive_pagination_values: false)
                end

                where(:page, :per_page, :error_message, :status) do
                  0   | nil  | nil                               | :success
                  -10 | nil  | nil                               | :success
                  'a' | nil | 'page is invalid'                  | :bad_request
                  nil | 0   | 'per_page has a value not allowed' | :bad_request
                  nil | -1  | nil                                | :success
                  nil | 'a' | 'per_page is invalid'              | :bad_request
                end

                with_them do
                  it 'returns a response' do
                    request

                    expect(response).to have_gitlab_http_status(status)

                    expect(json_response['error']).to eq(error_message) if error_message
                  end
                end

                context 'when per_page is below 0' do
                  let(:per_page) { -100 }

                  it 'returns 20 commits (default)' do
                    expect(Gitlab::Git::Commit).to receive(:where).with(
                      hash_including(ref: ref_name, limit: 20, offset: 0)
                    )

                    request
                  end
                end
              end
            end
          end

          context 'with order parameter' do
            let(:route) { "/projects/#{project_id}/repository/commits?ref_name=0031876&per_page=6&order=#{order}" }

            context 'set to topo' do
              let(:order) { 'topo' }

              # git log --graph -n 6 --pretty=format:"%h" --topo-order 0031876
              # *   0031876
              # |\
              # | * 48ca272
              # | * 335bc94
              # * | bf6e164
              # * | 9d526f8
              # |/
              # * 1039376
              it 'returns project commits ordered by topo order' do
                commits = project.repository.commits("0031876", limit: 6, order: 'topo')

                get api(route, current_user)

                expect(json_response.size).to eq(6)
                expect(json_response.map { |entry| entry["id"] }).to eq(commits.map(&:id))
              end
            end

            context 'set to default' do
              let(:order) { 'default' }

              # git log --graph -n 6 --pretty=format:"%h" --date-order 0031876
              # *   0031876
              # |\
              # * | bf6e164
              # | * 48ca272
              # * | 9d526f8
              # | * 335bc94
              # |/
              # * 1039376
              it 'returns project commits ordered by default order' do
                commits = project.repository.commits("0031876", limit: 6, order: 'default')

                get api(route, current_user)

                expect(json_response.size).to eq(6)
                expect(json_response.map { |entry| entry["id"] }).to eq(commits.map(&:id))
              end
            end

            context 'set to an invalid parameter' do
              let(:order) { 'invalid' }

              it_behaves_like '400 response' do
                let(:request) { get api(route, current_user) }
              end
            end
          end

          context 'with the optional trailers parameter' do
            it 'includes the Git trailers' do
              get api("/projects/#{project_id}/repository/commits?ref_name=6d394385cf567f80a8fd85055db1ab4c5295806f&trailers=true", current_user)

              commit = json_response[0]

              expect(commit['trailers']).to eq(
                'Signed-off-by' => 'Dmitriy Zaporozhets <dmitriy.zaporozhets@gmail.com>'
              )

              expect(commit['extended_trailers']).to eq(
                'Signed-off-by' => ['Dmitriy Zaporozhets <dmitriy.zaporozhets@gmail.com>']
              )
            end
          end
        end
      end

      context 'when user is an inherited member from the group' do
        context 'when project is public with private repository' do
          let(:project) { create(:project, :public, :repository, :repository_private, group: group) }

          context 'and user is a guest' do
            let(:current_user) { inherited_guest }

            it_behaves_like 'project commits'
          end
        end

        context 'when project is private' do
          let(:project) { create(:project, :private, :repository, group: group) }

          context 'and user is a guest' do
            let(:current_user) { inherited_guest }

            it_behaves_like '404 response' do
              let(:request) { get api(route) }
              let(:message) { '404 Project Not Found' }
            end
          end
        end
      end

      context 'when authenticated with a token that has the ai_workflows scope' do
        let(:oauth_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows]) }
        let(:commits) { project.repository.commits("master", limit: 2) }

        before do
          get api("/projects/#{project_id}/repository/commits", oauth_access_token: oauth_token)
        end

        it 'is successful' do
          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.first["id"]).to eq(commits.first.id)
        end
      end
    end

    context 'with keyset pagination' do
      include PaginationHelpers

      let(:current_user) { user }

      shared_examples 'rejects unsupported keyset parameter' do |params|
        it 'returns a 400 with a descriptive message', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset' }.merge(params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to include(::Repositories::CommitsFinder::KEYSET_PARAM_ERROR_SUFFIX)
        end
      end

      shared_examples 'paginates across keyset pages preserving order' do
        it 'paginates across pages preserving commit order', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }.merge(keyset_params)

          expect(response).to have_gitlab_http_status(:ok)
          first_page = json_response.map { |c| c['id'] }

          cursor = pagination_params_from_next_url(response)['page_token']
          expect(cursor).to be_present

          get api(route, current_user),
            params: { pagination: 'keyset', per_page: 2, page_token: cursor }.merge(keyset_params)

          expect(response).to have_gitlab_http_status(:ok)
          second_page = json_response.map { |c| c['id'] }

          expected = project.repository.commits(project.default_branch, keyset_params.merge(limit: 4)).map(&:id)
          expect(first_page + second_page).to eq(expected)
        end
      end

      shared_examples 'paginates across keyset pages without overlap' do
        it 'paginates across pages without dropping or duplicating commits', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }.merge(keyset_params)

          expect(response).to have_gitlab_http_status(:ok)
          first_page = json_response.map { |c| c['id'] }

          cursor = pagination_params_from_next_url(response)['page_token']
          expect(cursor).to be_present

          get api(route, current_user),
            params: { pagination: 'keyset', per_page: 2, page_token: cursor }.merge(keyset_params)

          expect(response).to have_gitlab_http_status(:ok)
          second_page = json_response.map { |c| c['id'] }

          expect(second_page).not_to eq(first_page)
          expect(first_page & second_page).to be_empty
        end
      end

      it 'returns commits and a next-page Link header for a full page', :aggregate_failures do
        get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to be_an(Array)
        expect(json_response.size).to eq(2)
        expect(response.headers['Link']).to match(/rel="next"/)
        expect(pagination_params_from_next_url(response)).to include('page_token')
      end

      it 'paginates using the cursor from the next page', :aggregate_failures do
        get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }
        first_page = json_response

        cursor = pagination_params_from_next_url(response)['page_token']

        get api(route, current_user), params: { pagination: 'keyset', per_page: 2, page_token: cursor }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).not_to eq(first_page)
      end

      context 'when per_page exceeds the maximum page size' do
        before do
          allow(Kaminari.config).to receive(:max_per_page).and_return(2)
        end

        it 'emits a next-page Link header that pages without overlap', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', per_page: 3 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.size).to eq(2)
          expect(response.headers['Link']).to match(/rel="next"/)
          first_page = json_response.pluck('id')

          get api(route, current_user), params: pagination_params_from_next_url(response)

          expect(response).to have_gitlab_http_status(:ok)
          second_page = json_response.pluck('id')
          expect(second_page.size).to eq(2)
          expect(first_page & second_page).to be_empty
        end
      end

      it 'does not emit a next-page Link header on the last page', :aggregate_failures do
        get api(route, current_user), params: { pagination: 'keyset', ref_name: '1039376', per_page: 100 }

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.headers['Link']).to be_nil
      end

      context 'when ref_name does not resolve or selects no commits' do
        using RSpec::Parameterized::TableSyntax

        where(:ref_name) do
          %w[
            does-not-exist deadbeef master~99999 master..does-not-exist does-not-exist...master ^does-not-exist
            master..master master...master master~2..master~1..master ..master master.. ^..master master..^
            does-not-exist^@ does-not-exist^! does-not-exist^- does-not-exist^-2
          ]
        end

        with_them do
          it 'returns an empty list without a next-page Link header like offset pagination', :aggregate_failures do
            get api(route, current_user), params: { pagination: 'keyset', ref_name: ref_name }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq([])
            expect(response.headers['Link']).to be_nil

            get api(route, current_user), params: { ref_name: ref_name }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq([])
          end
        end
      end

      context 'when a range endpoint is not a valid revision' do
        using RSpec::Parameterized::TableSyntax

        where(:ref_name) do
          [
            'master..-foo', '-foo..master', 'master..a b', 'a b..master',
            'master..master:README.md', 'master:README.md..master', '^master..a', 'master..^a'
          ]
        end

        with_them do
          it 'returns an empty list without looking up any endpoint when ListCommits fails', :aggregate_failures do
            allow_next_instance_of(Repository) do |repository|
              allow(repository).to receive(:list_commits).and_raise(Gitlab::Git::CommandError, 'list_commits failed')
            end
            expect(Gitlab::Git::Commit).not_to receive(:find_commit)

            get api(route, current_user), params: { pagination: 'keyset', ref_name: ref_name }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq([])
          end
        end
      end

      context 'when ref_name has no revisions to look up' do
        using RSpec::Parameterized::TableSyntax

        where(:ref_name) do
          %w[^ .. ...]
        end

        with_them do
          it 'returns an empty list when ListCommits fails', :aggregate_failures do
            allow_next_instance_of(Repository) do |repository|
              allow(repository).to receive(:list_commits).and_raise(Gitlab::Git::CommandError, 'list_commits failed')
            end
            expect(Gitlab::Git::Commit).not_to receive(:find_commit)

            get api(route, current_user), params: { pagination: 'keyset', ref_name: ref_name }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq([])
          end
        end
      end

      context 'when ref_name is a range whose endpoints resolve' do
        it 'returns the commits in the range' do
          get api(route, current_user), params: { pagination: 'keyset', ref_name: 'master..feature', per_page: 100 }

          expected = project.repository.commits('master..feature', limit: 100).map(&:id)
          expect(expected).to be_present
          expect(json_response.map { |c| c['id'] }).to eq(expected)
        end
      end

      context 'when Gitaly fails for a ref that resolves' do
        before do
          allow_next_instance_of(Repository) do |repository|
            allow(repository).to receive(:list_commits).and_raise(Gitlab::Git::CommandError, 'list_commits failed')
          end
        end

        context 'with a valid revision' do
          using RSpec::Parameterized::TableSyntax

          where(:ref_name) do
            [
              'feature', 'master..feature', 'master...feature', 'master..', '..master', 'master~1..master',
              'master~', 'master~1', 'master^', 'master^1', 'master~2^2', 'heads/master', 'refs/heads/master',
              'v1.1.0', 'master^{commit}', 'v1.1.0^{}', 'v1.1.0^{commit}', 'master^{/Merge}',
              'master@{upstream}', 'master^@', 'master^!', 'master^-', 'master^-2', 'master^..master'
            ]
          end

          with_them do
            it 'returns 500 for the ListCommits error', :aggregate_failures do
              get api(route, current_user), params: { pagination: 'keyset', ref_name: ref_name }

              expect(response).to have_gitlab_http_status(:internal_server_error)
              expect(json_response['message']).to include('list_commits failed')
            end
          end
        end

        it 'returns 500 for the ListCommits error when ref_name is omitted', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset' }

          expect(response).to have_gitlab_http_status(:internal_server_error)
          expect(json_response['message']).to include('list_commits failed')
        end

        context 'and the ref lookup fails too' do
          using RSpec::Parameterized::TableSyntax

          where(:error_class) do
            [
              Gitlab::Git::CommandError,
              Gitlab::Git::CommandTimedOut,
              Gitlab::Git::Repository::NoRepository,
              Gitlab::Git::ResourceExhaustedError,
              ArgumentError
            ]
          end

          with_them do
            it 'returns 500 for the original ListCommits error', :aggregate_failures do
              allow(Gitlab::Git::Commit).to receive(:find_commit).and_raise(error_class, 'find_commit failed')

              get api(route, current_user), params: { pagination: 'keyset', ref_name: 'feature' }

              expect(response).to have_gitlab_http_status(:internal_server_error)
              expect(json_response['message']).to include('Gitlab::Git::CommandError (list_commits failed)')
            end
          end
        end

        it 'surfaces a non-Gitaly error from the ref lookup as itself', :aggregate_failures do
          allow(Gitlab::Git::Commit).to receive(:find_commit).and_raise(NoMethodError, 'find_commit bug')

          get api(route, current_user), params: { pagination: 'keyset', ref_name: 'feature' }

          expect(response).to have_gitlab_http_status(:internal_server_error)
          expect(json_response['message']).to include('NoMethodError (find_commit bug)')
        end

        it 'returns 500 with all=true without looking up the ref', :aggregate_failures do
          expect(Gitlab::Git::Commit).not_to receive(:find_commit)

          get api(route, current_user), params: { pagination: 'keyset', all: true, ref_name: 'does-not-exist' }

          expect(response).to have_gitlab_http_status(:internal_server_error)
          expect(json_response['message']).to include('list_commits failed')
        end
      end

      context 'when Gitaly reports the revision as not found' do
        using RSpec::Parameterized::TableSyntax

        before do
          allow_next_instance_of(Repository) do |repository|
            allow(repository).to receive(:list_commits)
              .and_raise(Gitlab::Git::Repository::CommitNotFound, 'revision not found')
          end
        end

        where(:ref_name) do
          %w[does-not-exist feature]
        end

        with_them do
          it 'returns an empty list without a next-page Link header or a ref lookup', :aggregate_failures do
            expect(Gitlab::Git::Commit).not_to receive(:find_commit)

            get api(route, current_user), params: { pagination: 'keyset', ref_name: ref_name }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq([])
            expect(response.headers['Link']).to be_nil
          end
        end

        it 'returns 500 with all=true without looking up the ref', :aggregate_failures do
          expect(Gitlab::Git::Commit).not_to receive(:find_commit)

          get api(route, current_user), params: { pagination: 'keyset', all: true, ref_name: 'does-not-exist' }

          expect(response).to have_gitlab_http_status(:internal_server_error)
          expect(json_response['message']).to include('revision not found')
        end
      end

      context 'with all=true' do
        it_behaves_like 'paginates across keyset pages without overlap' do
          let(:keyset_params) { { all: true } }
        end
      end

      context 'with an unsupported parameter' do
        it_behaves_like 'rejects unsupported keyset parameter', { follow: true }
      end

      context 'with trailers=true' do
        # The tip of this ref carries a Signed-off-by trailer in its message.
        let(:ref_name) { '6d394385cf567f80a8fd85055db1ab4c5295806f' }
        let(:signed_off_by) { 'Dmitriy Zaporozhets <dmitriy.zaporozhets@gmail.com>' }

        it 'includes the Git trailers', :aggregate_failures do
          get api(route, current_user),
            params: { pagination: 'keyset', ref_name: ref_name, trailers: true, per_page: 1 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.first['trailers']).to eq('Signed-off-by' => signed_off_by)
          expect(json_response.first['extended_trailers']).to eq('Signed-off-by' => [signed_off_by])
        end

        it 'omits the trailers when they are not requested', :aggregate_failures do
          get api(route, current_user),
            params: { pagination: 'keyset', ref_name: ref_name, per_page: 1 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.first['trailers']).to eq({})
          expect(json_response.first['extended_trailers']).to eq({})
        end
      end

      context 'with first_parent=true' do
        it 'returns only first-parent history', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', first_parent: true, per_page: 100 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to be_an(Array)
          expect(json_response).to be_present

          returned_ids = json_response.map { |c| c['id'] }
          expected_ids = project.repository.commits(project.default_branch, first_parent: true, limit: 100).map(&:id)
          expect(returned_ids).to eq(expected_ids)
        end

        it 'returns fewer commits than first_parent=false (proves the filter takes effect)', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', first_parent: true, per_page: 100 }
          first_parent_ids = json_response.map { |c| c['id'] }

          get api(route, current_user), params: { pagination: 'keyset', first_parent: false, per_page: 100 }
          full_ids = json_response.map { |c| c['id'] }

          expect(first_parent_ids.size).to be < full_ids.size
        end

        it_behaves_like 'paginates across keyset pages preserving order' do
          let(:keyset_params) { { first_parent: true } }
        end
      end

      context 'with order=topo' do
        it 'returns commits in topological order', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', order: 'topo', per_page: 100 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to be_an(Array)
          expect(json_response).to be_present

          expected = project.repository.commits(project.default_branch, order: 'topo', limit: 100).map(&:id)
          expect(json_response.map { |c| c['id'] }).to eq(expected)
        end

        it_behaves_like 'paginates across keyset pages preserving order' do
          let(:keyset_params) { { order: 'topo' } }
        end
      end

      context 'with order=default' do
        it 'accepts order=default and returns commits', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', order: 'default', per_page: 5 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to be_present
        end
      end

      context 'with a path filter' do
        let(:path) { 'files/ruby/popen.rb' }

        it 'returns only commits that touch the path and matches offset pagination', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', path: path, per_page: 100 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to be_an(Array)
          expect(json_response).to be_present

          returned_ids = json_response.map { |c| c['id'] }
          expected_ids = project.repository.commits(project.default_branch, path: path, limit: 100).map(&:id)
          expect(returned_ids).to eq(expected_ids)
        end

        it 'strips a leading slash from the path', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', path: "/#{path}", per_page: 100 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.map { |c| c['id'] })
            .to match_array(project.repository.commits(project.default_branch, path: path, limit: 100).map(&:id))
        end

        context 'with all=true' do
          it 'succeeds and filters by path', :aggregate_failures do
            get api(route, current_user), params: { pagination: 'keyset', path: path, all: true, per_page: 100 }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to be_present

            returned_ids = json_response.map { |c| c['id'] }
            expected_ids = project.repository.commits(nil, all: true, path: path, limit: 100).map(&:id)
            expect(returned_ids).to match_array(expected_ids)
          end
        end

        it_behaves_like 'paginates across keyset pages without overlap' do
          let(:keyset_params) { { path: path } }
        end

        context 'with a glob metacharacter in the path' do
          let_it_be(:literal_path) { 'files/ruby/star*.rb' }
          let_it_be(:glob_branch) do
            project.repository.create_file(
              user, literal_path, 'puts "star"',
              message: 'Add file with a literal glob metacharacter',
              branch_name: 'glob-metacharacter-test',
              start_branch_name: project.default_branch
            )

            'glob-metacharacter-test'
          end

          it 'matches offset pagination for the literal path', :aggregate_failures do
            get api(route, current_user),
              params: { pagination: 'keyset', ref_name: glob_branch, path: literal_path, per_page: 100 }

            expect(response).to have_gitlab_http_status(:ok)
            keyset_ids = json_response.map { |c| c['id'] }
            offset_ids = project.repository.commits(glob_branch, path: literal_path, limit: 100).map(&:id)

            expect(keyset_ids).to be_present
            expect(offset_ids).to be_present
            expect(keyset_ids).to match_array(offset_ids)
          end

          it 'treats the path literally rather than expanding the glob', :aggregate_failures do
            get api(route, current_user),
              params: { pagination: 'keyset', ref_name: glob_branch, path: 'files/ruby/*.rb', per_page: 100 }

            expect(response).to have_gitlab_http_status(:ok)
            keyset_ids = json_response.map { |c| c['id'] }
            offset_ids = project.repository.commits(glob_branch, path: 'files/ruby/*.rb', limit: 100).map(&:id)

            expect(keyset_ids).to be_empty
            expect(offset_ids).to be_empty
            expect(keyset_ids).to match_array(offset_ids)
          end
        end

        context 'with a path that never existed' do
          it 'returns an empty array with a 200', :aggregate_failures do
            get api(route, current_user), params: { pagination: 'keyset', path: 'does/not/exist', per_page: 100 }

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response).to eq([])
          end
        end

        context 'when the path was renamed in its history' do
          let(:ref_name) { 'blame-on-renamed' }
          let(:path) { 'files/plain_text/renamed' }

          it 'returns literal-path history, unlike offset pagination with follow=true', :aggregate_failures do
            get api(route, current_user),
              params: { ref_name: ref_name, path: path, follow: true, per_page: 100 }

            expect(response).to have_gitlab_http_status(:ok)
            followed_ids = json_response.map { |c| c['id'] }
            expect(followed_ids).to be_present

            get api(route, current_user),
              params: { pagination: 'keyset', ref_name: ref_name, path: path, per_page: 100 }

            expect(response).to have_gitlab_http_status(:ok)
            keyset_ids = json_response.map { |c| c['id'] }
            literal_ids = project.repository.commits(ref_name, path: path, limit: 100).map(&:id)

            expect(literal_ids).to be_present
            expect(keyset_ids).to match_array(literal_ids)
            expect(keyset_ids).not_to match_array(followed_ids)
          end
        end
      end

      context 'when the finder raises a generic ArgumentError' do
        it 'surfaces the ref_name is invalid fallback, not the keyset message', :aggregate_failures do
          allow_next_instance_of(::Repositories::CommitsFinder) do |finder|
            allow(finder).to receive(:execute).and_raise(ArgumentError, 'some unrelated gitaly error')
          end

          get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message']).to eq('ref_name is invalid')
        end
      end

      context 'with an invalid pagination value' do
        it 'is rejected by Grape with a 400', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'banana' }

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error']).to include('pagination')
        end
      end

      context 'with a malformed page_token' do
        # Unlike the tags endpoint (which validates the ref and returns 422),
        # the commits keyset path passes page_token straight to Gitaly's
        # ListCommits RPC without pre-validation. Gitaly treats an unknown
        # cursor as a starting point with no matching commits, so the endpoint
        # returns 200 with an empty page and no next-page Link header.
        it 'returns 200 with an empty page and no next-page Link header', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', per_page: 2, page_token: 'not-a-real-cursor' }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to eq([])
          expect(response.headers['Link']).to be_nil
        end
      end

      context 'with an empty repository' do
        let_it_be(:empty_project) { create(:project, :empty_repo, creator: user) }

        let(:route) { "/projects/#{empty_project.id}/repository/commits" }

        before do
          empty_project.add_maintainer(user)
          stub_feature_flags(commits_keyset_pagination: empty_project)
        end

        it 'returns an empty array without erroring', :aggregate_failures do
          get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to eq([])
        end
      end
    end

    context 'when commits_keyset_pagination is disabled' do
      let(:current_user) { user }

      before do
        stub_feature_flags(commits_keyset_pagination: false)
      end

      it 'falls back to legacy offset pagination instead of erroring', :aggregate_failures do
        get api(route, current_user), params: { pagination: 'keyset', per_page: 2 }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to be_an(Array)
        expect(json_response.size).to eq(2)
        # Legacy offset pagination uses page-number headers, never a keyset page_token cursor.
        expect(response.headers['Link'].to_s).not_to include('page_token')
        expect(response.headers['X-Page']).to eq('1')
      end

      it 'still honors ?page=N under the legacy path (different commits per page)', :aggregate_failures do
        get api(route, current_user), params: { pagination: 'keyset', per_page: 2, page: 1 }
        first_page = json_response.map { |c| c['id'] }

        get api(route, current_user), params: { pagination: 'keyset', per_page: 2, page: 2 }
        second_page = json_response.map { |c| c['id'] }

        expect(response).to have_gitlab_http_status(:ok)
        expect(second_page).not_to eq(first_page)
      end

      it 'does not reject params that are unsupported under keyset pagination' do
        get api(route, current_user), params: { pagination: 'keyset', first_parent: true }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end
end
