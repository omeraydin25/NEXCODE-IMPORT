# frozen_string_literal: true

RSpec.shared_examples 'AccessLevel type objects contains user and group' do |access_level_kind|
  let(:protected_branch) { create(:protected_branch, default_access_level: false, project: project) }
  let(:user_access_level) { access_levels.for_user.first }
  let(:group_access_level) { access_levels.for_group.first }
  let(:user_access_level_data) { access_levels_data.find { |data| data['user'].present? } }
  let(:group_access_level_data) { access_levels_data.find { |data| data['group'].present? } }

  context 'when request AccessLevel type objects as a maintainer' do
    describe 'query' do
      include_context 'when user tracking is disabled'

      let(:fields) { all_graphql_fields_for("#{access_level_kind.to_s.classify}AccessLevel") }

      it 'avoids N+1 queries', :use_sql_query_cache, :aggregate_failures do
        create(
          "protected_branch_#{access_level_kind}_access_level",
          protected_branch: protected_branch,
          group: create(:project_group_link, project: protected_branch.project).group
        )
        create(
          "protected_branch_#{access_level_kind}_access_level",
          protected_branch: protected_branch,
          user: create(:user, developer_of: project)
        )

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql(query, current_user: current_user, variables: variables)
        end

        create(
          "protected_branch_#{access_level_kind}_access_level",
          protected_branch: protected_branch,
          group: create(:project_group_link, project: protected_branch.project).group
        )
        create(
          "protected_branch_#{access_level_kind}_access_level",
          protected_branch: protected_branch,
          user: create(:user, developer_of: project)
        )

        expect do
          post_graphql(query, current_user: current_user, variables: variables)
        end.not_to exceed_all_query_limit(control)
      end
    end

    describe 'response' do
      before do
        create(
          "protected_branch_#{access_level_kind}_access_level",
          protected_branch: protected_branch,
          group: create(:project_group_link, project: protected_branch.project).group
        )
        create(
          "protected_branch_#{access_level_kind}_access_level",
          protected_branch: protected_branch,
          user: create(:user, developer_of: project)
        )
        post_graphql(query, current_user: current_user, variables: variables)
      end

      it_behaves_like 'a working graphql query'

      it 'returns all the access level attributes' do
        expect(user_access_level_data['accessLevel']).to eq(user_access_level.access_level)
        expect(user_access_level_data['accessLevelDescription']).to eq(user_access_level.humanize)
        expect(user_access_level_data.dig('user', 'name')).to eq(user_access_level.user.name)
        expect(user_access_level_data.dig('group', 'name')).to be_nil

        expect(group_access_level_data['accessLevel']).to eq(group_access_level.access_level)
        expect(group_access_level_data['accessLevelDescription']).to eq(group_access_level.humanize)
        expect(group_access_level_data.dig('group', 'name')).to eq(group_access_level.group.name)
        expect(group_access_level_data.dig('user', 'name')).to be_nil
      end
    end
  end

  describe 'granular PAT authorization of the access level group' do
    let_it_be(:access_level_group) { create(:group, :private, developers: current_user) }

    let(:fields) { 'group { id }' }
    let(:project_permissions) { %w[read_project read_branch_rule read_protected_branch] }
    let(:access_level_group_ids) { access_levels_data.filter_map { |data| data.dig('group', 'id') } }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }, variables: variables) }

    before do
      create(:project_group_link, project: project, group: access_level_group)
      create(
        "protected_branch_#{access_level_kind}_access_level",
        protected_branch: protected_branch,
        group: access_level_group
      )
    end

    context 'when the token does not cover the group' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: project_permissions)
      end

      it 'returns the access levels without their group', :aggregate_failures do
        request

        expect(graphql_errors).to be_nil
        expect(access_levels_data).to be_present
        expect(access_level_group_ids).to be_empty
      end

      context 'when more groups have access levels' do
        include_context 'when user tracking is disabled'

        it 'avoids N+1 queries', :use_sql_query_cache do
          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            post_graphql(query, token: { personal_access_token: pat }, variables: variables)
          end

          another_group = create(:group, :private, developers: current_user)
          create(:project_group_link, project: project, group: another_group)
          create(
            "protected_branch_#{access_level_kind}_access_level",
            protected_branch: protected_branch,
            group: another_group
          )

          expect do
            post_graphql(query, token: { personal_access_token: pat }, variables: variables)
          end.not_to exceed_all_query_limit(control)
        end
      end
    end

    context 'when the token also reads the group' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: project_permissions,
          additional_scopes: [{ boundary: ::Authz::Boundary.for(access_level_group), permissions: %w[read_group] }])
      end

      it 'returns the group of the access level', :aggregate_failures do
        request

        expect(graphql_errors).to be_nil
        expect(access_level_group_ids).to contain_exactly(access_level_group.to_global_id.to_s)
      end
    end
  end
end
