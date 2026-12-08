# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Releases, :aggregate_failures, feature_category: :release_orchestration do
  let_it_be(:guest) { create(:user) }

  describe 'GET /groups/:id/releases' do
    let_it_be(:user1) { create(:user, can_create_group: false) }
    let_it_be(:admin) { create(:admin) }
    let_it_be(:group1, freeze: false) { create(:group) }
    let_it_be(:group2) { create(:group, :private) }
    let_it_be(:project1, freeze: false) { create(:project, namespace: group1) }
    let_it_be(:project2, freeze: false) { create(:project, namespace: group2) }
    let_it_be(:project3, freeze: false) { create(:project, namespace: group1, path: 'test', visibility_level: Gitlab::VisibilityLevel::PRIVATE) }
    let_it_be(:release1, freeze: false) { create(:release, project: project1) }
    let_it_be(:release2, freeze: false) { create(:release, project: project2) }
    let_it_be(:release3) { create(:release, project: project3) }

    it_behaves_like 'GET request permissions for admin mode' do
      let(:path) { "/groups/#{group1.id}/releases" }
    end

    context 'when authenticated as owner', :enable_admin_mode do
      it 'gets releases from all projects in the group' do
        get api("/groups/#{group1.id}/releases", admin)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.length).to eq(2)
        expect(json_response.pluck('name')).to match_array([release1.name, release3.name])
      end

      it 'respects order by parameters' do
        create(:release, project: project1, released_at: DateTime.now + 1.day)
        get api("/groups/#{group1.id}/releases", admin), params: { sort: 'desc' }

        expect(DateTime.parse(json_response[0]["released_at"]))
          .to be > DateTime.parse(json_response[1]["released_at"])
      end

      it 'paginates releases with total headers', :aggregate_failures do
        get api("/groups/#{group1.id}/releases", admin), params: { per_page: 1, page: 2 }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response.pluck('name')).to eq([release1.name]) # equal released_at, so the lower id comes second
        expect(response.headers).to include('X-Total' => '2', 'X-Total-Pages' => '2')
      end

      context 'when the count exceeds the count limit' do
        before do
          stub_const('Kaminari::ActiveRecordRelationMethods::MAX_COUNT_LIMIT', 1)
        end

        it 'paginates releases without total headers', :aggregate_failures do
          get api("/groups/#{group1.id}/releases", admin), params: { per_page: 1, page: 1 }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.pluck('name')).to eq([release3.name])
          expect(response.headers).to include('X-Next-Page' => '2')
          expect(response.headers).not_to include('X-Total')
        end
      end

      it 'respects the simple parameter' do
        get api("/groups/#{group1.id}/releases", admin), params: { simple: true }

        expect(json_response[0].keys).not_to include("assets")
      end

      it 'denies access to private groups' do
        get api("/groups/#{group2.id}/releases", user1), params: { simple: true }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when authenticated as guest' do
      before_all do
        group1.add_guest(guest)
      end

      it_behaves_like 'authorizing granular token permissions', :read_release do
        let(:boundary_object) { group1 }
        let(:user) { guest }
        let(:request) do
          get api("/groups/#{group1.id}/releases", personal_access_token: pat)
        end
      end

      it "does not expose tag, commit, source code or helper paths" do
        get api("/groups/#{group1.id}/releases", guest)

        expect(response).to match_response_schema('public_api/v4/release/releases_for_guest')
        expect(json_response[0]['assets']['count']).to eq(release1.links.count)
        expect(json_response[0]['commit_path']).to be_nil
        expect(json_response[0]['tag_path']).to be_nil
      end
    end

    context 'performance testing' do
      shared_examples 'avoids N+1 queries' do |query_params = {}|
        context 'with subgroups' do
          let(:group) { create(:group) }
          let(:request_params) { query_params.merge({ include_subgroups: true }) }

          def get_group_releases
            get api("/groups/#{group.id}/releases", admin, admin_mode: true), params: request_params
          end

          it 'include_subgroups avoids N+1 queries', :use_sql_query_cache do
            subgroup_project = create(:project, namespace: create(:group, parent: group))
            create(:release, project: subgroup_project)

            get_group_releases
            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.size).to eq(1)

            control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
              get_group_releases
            end

            create_list(:release, 3, project: subgroup_project)

            expect do
              get_group_releases
            end.not_to exceed_all_query_limit(control)
            expect(json_response.size).to eq(4)
          end
        end
      end

      it_behaves_like 'avoids N+1 queries'
      it_behaves_like 'avoids N+1 queries', { simple: true }
    end
  end
end
