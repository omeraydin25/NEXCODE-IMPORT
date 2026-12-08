# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading the CI/CD job token scope with a fine-grained personal access token',
  feature_category: :continuous_integration do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :private) }
  let_it_be(:target_project) { create(:project, :private) }
  let_it_be(:target_group) { create(:group, :private) }
  let_it_be(:origin_project) { create(:project, :private) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  let(:boundary_object) { project }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before_all do
    create(:ci_job_token_project_scope_link, source_project: project, target_project: target_project,
      direction: :inbound)
    create(:ci_job_token_group_scope_link, source_project: project, target_group: target_group)
    create(:ci_job_token_authorization, origin_project: origin_project, accessed_project: project)
  end

  def project_query(fields)
    graphql_query_for(:project, { full_path: project.full_path }, "id #{fields}")
  end

  describe 'ciJobTokenScope' do
    let(:query) do
      project_query(<<~FIELDS)
        ciJobTokenScope {
          inboundAllowlistCount
          inboundAllowlist { nodes { fullPath } }
          groupsAllowlist { nodes { fullPath } }
        }
      FIELDS
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_job_token_scope_allowlist]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project ci_job_token_scope] }
    end

    context 'when the token can read the job token scope allowlist' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[read_project read_job_token_scope_allowlist])
      end

      it 'returns the job token scope' do
        request

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :ci_job_token_scope, :inbound_allowlist_count)).to eq(2)
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) { %i[project ci_job_token_scope inbound_allowlist nodes] + [0, :full_path] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) { %i[project ci_job_token_scope groups_allowlist nodes] + [0, :full_path] }
    end
  end

  describe 'ciJobTokenScopeAllowlist' do
    let(:query) do
      project_query(<<~FIELDS)
        ciJobTokenScopeAllowlist {
          projectsAllowlist {
            nodes { direction target { ... on CiJobTokenAccessibleProject { fullPath } } }
          }
          groupsAllowlist {
            nodes { direction target { ... on CiJobTokenAccessibleGroup { fullPath } } }
          }
        }
      FIELDS
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_job_token_scope_allowlist]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project ci_job_token_scope_allowlist] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) { %i[project ci_job_token_scope_allowlist] }
    end

    context 'when the token can read the job token scope allowlist' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[read_project read_job_token_scope_allowlist])
      end

      it 'returns the allowlist entries', :aggregate_failures do
        request

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :ci_job_token_scope_allowlist, :projects_allowlist, :nodes, :direction))
          .to contain_exactly('inbound')
        expect(graphql_data_at(:project, :ci_job_token_scope_allowlist, :groups_allowlist, :nodes, :direction))
          .to contain_exactly('inbound')
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) do
        %i[project ci_job_token_scope_allowlist projects_allowlist nodes] + [0, :target, :full_path]
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) do
        %i[project ci_job_token_scope_allowlist groups_allowlist nodes] + [0, :target, :full_path]
      end
    end
  end

  describe 'ciJobTokenAuthLogs' do
    let(:query) do
      project_query('ciJobTokenAuthLogs { nodes { lastAuthorizedAt originProject { fullPath } } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_job_token_scope_allowlist]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project ci_job_token_auth_logs] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) { %i[project ci_job_token_auth_logs nodes] + [0, :last_authorized_at] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job_token_scope_allowlist] do
      let(:skipped_data_path) { %i[project ci_job_token_auth_logs nodes] + [0, :origin_project, :full_path] }
    end
  end
end
