# frozen_string_literal: true

require 'spec_helper'
require_relative './shared'

# NOTE: Even though this `single workspacesAgentConfig` spec only has no fields to test, we still use similar
#       shared examples patterns and structure as the other multi-model query specs, for consistency.

RSpec.describe 'Query.project.clusterAgent.workspacesAgentConfig', feature_category: :workspaces do
  include_context 'for a Query.project.clusterAgent.workspacesAgentConfig query'

  it_behaves_like 'single workspacesAgentConfig query'

  context 'with a fine-grained personal access token' do
    using RSpec::Parameterized::TableSyntax

    include_context 'in licensed environment'

    let_it_be(:configured_agent) { create(:cluster_agent, project: project) }
    let_it_be(:configured_agent_config) do
      create(:workspaces_agent_config, agent: configured_agent,
        default_resources_per_workspace_container: {
          limits: { cpu: '1', memory: '1Gi' }, requests: { cpu: '0.5', memory: '512Mi' }
        },
        max_resources_per_workspace: { limits: { cpu: '2', memory: '4Gi' }, requests: { cpu: '1', memory: '1Gi' } },
        image_pull_secrets: [{ name: 'registry-secret', namespace: 'default' }])
    end

    let(:user) { authorized_user }
    let(:boundary_object) { project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:token_assignables) do
      token_permissions.map { |p| ::Authz::PermissionGroups::Assignable.preferred_for_permission(p).name }
    end

    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: token_assignables)
    end

    let(:fields) do
      <<~QUERY
        clusterAgent(name: "#{configured_agent.name}") {
          workspacesAgentConfig {
            id
            annotations { key value }
            labels { key value }
            defaultResourcesPerWorkspaceContainer {
              limits { cpu memory }
              requests { cpu memory }
            }
            maxResourcesPerWorkspace {
              limits { cpu memory }
              requests { cpu memory }
            }
            networkPolicyEgress { allow except }
            imagePullSecrets { name namespace }
          }
        }
      QUERY
    end

    let(:config_path) { %i[project clusterAgent workspacesAgentConfig] }

    where(:parent_field, :skipped_field_path) do
      'workspacesAgentConfig' | %i[id]
      'defaultResourcesPerWorkspaceContainer' | %i[defaultResourcesPerWorkspaceContainer limits cpu]
      'maxResourcesPerWorkspace' | %i[maxResourcesPerWorkspace requests cpu]
      'limits' | %i[maxResourcesPerWorkspace limits memory]
      'requests' | %i[defaultResourcesPerWorkspaceContainer requests memory]
      'networkPolicyEgress' | %i[networkPolicyEgress allow]
      'imagePullSecrets' | %i[imagePullSecrets name]
    end

    with_them do
      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        %i[read_project read_workspaces_agent_config] do
        let(:skipped_data_path) { config_path + skipped_field_path }
      end
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { config_path }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field',
      %i[read_project read_cluster_agent] do
      let(:parent_data_path) { %i[project clusterAgent] }
      let(:field_data_path) { config_path }

      before do
        allow_next_found_instance_of(PersonalAccessToken) do |token|
          allow(token).to receive(:permitted_for_boundary?).and_call_original
          allow(token).to receive(:permitted_for_boundary?)
            .with(anything, :read_workspaces_agent_config).and_return(false)
        end
      end
    end

    context 'when the token can read the cluster agent' do
      let(:token_permissions) { %i[read_project read_cluster_agent] }

      it 'returns the workspaces configuration of the agent', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(*config_path, :id)).to eq(configured_agent_config.to_global_id.to_s)
        expect(graphql_data_at(*config_path, :annotations)).to be_empty
        expect(graphql_data_at(*config_path, :labels)).to be_empty
        expect(graphql_data_at(*config_path, :defaultResourcesPerWorkspaceContainer, :limits, :cpu)).to eq('1')
        expect(graphql_data_at(*config_path, :defaultResourcesPerWorkspaceContainer, :requests, :memory))
          .to eq('512Mi')
        expect(graphql_data_at(*config_path, :maxResourcesPerWorkspace, :limits, :memory)).to eq('4Gi')
        expect(graphql_data_at(*config_path, :maxResourcesPerWorkspace, :requests, :cpu)).to eq('1')
        expect(graphql_data_at(*config_path, :networkPolicyEgress, :allow)).to match_array(%w[0.0.0.0/0])
        expect(graphql_data_at(*config_path, :networkPolicyEgress, :except)).to include('10.0.0.0/8')
        expect(graphql_data_at(*config_path, :imagePullSecrets, :name)).to match_array(%w[registry-secret])
      end
    end
  end
end
