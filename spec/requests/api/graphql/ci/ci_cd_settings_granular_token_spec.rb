# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading CI/CD settings with a fine-grained personal access token',
  feature_category: :continuous_integration do
  include GraphqlHelpers

  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  describe 'Project.ciCdSettings' do
    let_it_be(:project) { create(:project, :private) }
    let_it_be(:user) { create(:user, maintainer_of: project) }

    let(:boundary_object) { project }
    let(:query) do
      graphql_query_for(:project, { full_path: project.full_path }, 'id ciCdSettings { jobTokenScopeEnabled }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_ci_cd_setting]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project ci_cd_settings] }
    end

    context 'when the token can read the CI/CD settings' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[read_project read_ci_cd_setting])
      end

      it 'returns the CI/CD settings' do
        request

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :ci_cd_settings, :job_token_scope_enabled)).to be(false)
      end
    end
  end

  describe 'ciCdSettings of a group' do
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:user) { create(:user, owner_of: group) }

    let(:boundary_object) { group }

    context 'when read through Group' do
      let(:query) do
        graphql_query_for(:group, { full_path: group.full_path }, 'id ciCdSettings { pipelineVariablesDefaultRole }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_group, :read_ci_namespace_settings]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group id] }
        let(:field_data_path) { %i[group ci_cd_settings] }
      end

      context 'when the token can read the namespace CI/CD settings' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group),
            permissions: %w[read_group read_ci_namespace_settings])
        end

        it 'returns the CI/CD settings' do
          request

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:group, :ci_cd_settings, :pipeline_variables_default_role)).to be_present
        end
      end
    end

    context 'when read through Namespace' do
      let(:query) do
        graphql_query_for(:namespace, { full_path: group.full_path },
          'id ciCdSettings { pipelineVariablesDefaultRole }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL',
        [:read_namespace, :read_ci_namespace_settings]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_namespace do
        let(:parent_data_path) { %i[namespace id] }
        let(:field_data_path) { %i[namespace ci_cd_settings] }
      end

      context 'when the token can read the namespace CI/CD settings' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group),
            permissions: %w[read_namespace read_ci_namespace_settings])
        end

        it 'returns the CI/CD settings' do
          request

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:namespace, :ci_cd_settings, :pipeline_variables_default_role)).to be_present
        end
      end
    end
  end

  describe 'ciApplicationSettings' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_application_setting do
      let(:user) { create(:user, :admin) }
      let(:boundary_object) { :instance }
      let(:query) { graphql_query_for(:ci_application_settings, {}, 'keepLatestArtifact') }
    end
  end
end
