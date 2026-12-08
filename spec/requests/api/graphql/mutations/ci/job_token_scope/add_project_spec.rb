# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'CiJobTokenScopeAddProject', feature_category: :continuous_integration do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, ci_outbound_job_token_scope_enabled: true) }
  let_it_be(:target_project) { create(:project) }

  let(:variables) do
    {
      project_path: project.full_path,
      target_project_path: target_project.full_path
    }
  end

  let(:mutation) do
    graphql_mutation(:ci_job_token_scope_add_project, variables) do
      <<~QL
        errors
        ciJobTokenScope {
          projects {
            nodes {
              path
            }
          }
        }
        ciJobTokenScopeAllowlistEntry {
          sourceProject {
            fullPath
          }
          target {
            ... on CiJobTokenAccessibleProject {
              fullPath
            }
          }
          direction
          addedBy {
            username
          }
          createdAt
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:ci_job_token_scope_add_project) }

  context 'when unauthorized' do
    let_it_be(:current_user) { create(:user, developer_of: project) }

    context 'when not a maintainer' do
      it 'has graphql errors' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(graphql_errors).not_to be_empty
      end
    end
  end

  context 'when authorized' do
    let_it_be(:current_user) { create(:user, maintainer_of: project, guest_of: target_project) }

    it 'adds the target project to the inbound job token scope', :aggregate_failures do
      expect do
        post_graphql_mutation(mutation, current_user: current_user)
        expect(response).to have_gitlab_http_status(:success)

        created_link = Ci::JobToken::ProjectScopeLink.last

        expect(mutation_response.dig('ciJobTokenScope', 'projects', 'nodes')).not_to be_empty

        expect(mutation_response.dig('ciJobTokenScopeAllowlistEntry', 'sourceProject', 'fullPath')).to eq(project.full_path)
        expect(mutation_response.dig('ciJobTokenScopeAllowlistEntry', 'target', 'fullPath')).to eq(target_project.full_path)
        expect(mutation_response.dig('ciJobTokenScopeAllowlistEntry', 'direction')).to eq('inbound')
        expect(mutation_response.dig('ciJobTokenScopeAllowlistEntry', 'addedBy', 'username')).to eq(current_user.username)
        expect(mutation_response.dig('ciJobTokenScopeAllowlistEntry', 'createdAt')).to eq(created_link.created_at.iso8601)
      end.to change { Ci::JobToken::ProjectScopeLink.inbound.count }.by(1)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_job_token_scope_allowlist do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:mutation) do
        graphql_mutation(:ci_job_token_scope_add_project,
          { project_path: project.full_path, target_project_path: target_project.full_path }, 'errors')
      end

      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    it 'returns the allowlist entry to a token that can also read the allowlist' do
      pat = create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
        permissions: %w[create_job_token_scope_allowlist read_job_token_scope_allowlist])
      entry_mutation = graphql_mutation(:ci_job_token_scope_add_project,
        { project_path: project.full_path, target_project_path: target_project.full_path },
        'errors ciJobTokenScopeAllowlistEntry { direction }')

      post_graphql_mutation(entry_mutation, token: { personal_access_token: pat })

      expect(graphql_errors).to be_nil
      expect(mutation_response.dig('ciJobTokenScopeAllowlistEntry', 'direction')).to eq('inbound')
    end

    it 'returns no allowlist entry to a token that can only add to the allowlist', :aggregate_failures do
      pat = create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
        permissions: %w[create_job_token_scope_allowlist])
      entry_mutation = graphql_mutation(:ci_job_token_scope_add_project,
        { project_path: project.full_path, target_project_path: target_project.full_path },
        'errors ciJobTokenScopeAllowlistEntry { direction }')

      expect { post_graphql_mutation(entry_mutation, token: { personal_access_token: pat }) }
        .to change { Ci::JobToken::ProjectScopeLink.inbound.count }.by(1)
      expect(graphql_errors).to be_nil
      expect(mutation_response['ciJobTokenScopeAllowlistEntry']).to be_nil
    end

    context 'when invalid target project is provided' do
      before do
        variables[:target_project_path] = 'unknown/project'
      end

      it 'has mutation errors' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['errors']).to contain_exactly(Ci::JobTokenScope::EditScopeValidations::TARGET_PROJECT_UNAUTHORIZED_OR_UNFOUND)
      end
    end
  end
end
