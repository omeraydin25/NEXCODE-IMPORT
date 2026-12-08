# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting Alert Management HTTP Integrations', feature_category: :incident_management do
  include ::Gitlab::Routing.url_helpers
  include GraphqlHelpers

  let(:params) { {} }

  let_it_be(:payload_example) do
    {
      alert: {
        desc: 'Alert description',
        name: 'Alert name'
      }
    }
  end

  let_it_be(:payload_attribute_mapping) do
    {
      title: { path: %w[alert name], type: 'string' },
      description: { path: %w[alert desc], type: 'string', label: 'Description' }
    }
  end

  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:inactive_http_integration) { create(:alert_management_http_integration, :inactive, project: project) }
  let_it_be(:other_project_http_integration) { create(:alert_management_http_integration) }
  let_it_be(:active_http_integration) do
    create(
      :alert_management_http_integration,
      project: project,
      payload_example: payload_example,
      payload_attribute_mapping: payload_attribute_mapping
    )
  end

  let(:fields) do
    <<~QUERY
      nodes {
        #{all_graphql_fields_for('AlertManagementHttpIntegration')}
      }
    QUERY
  end

  let(:query) do
    graphql_query_for(
      'project',
      { 'fullPath' => project.full_path },
      query_graphql_field('alertManagementHttpIntegrations', params, fields)
    )
  end

  before do
    stub_licensed_features(multiple_alert_http_integrations: true)
  end

  context 'with integrations' do
    let(:integrations) { graphql_data.dig('project', 'alertManagementHttpIntegrations', 'nodes') }

    context 'without project permissions' do
      let(:current_user) { guest }

      before do
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'

      specify { expect(integrations).to be_nil }
    end

    context 'with developer permissions' do
      let(:current_user) { developer }

      before do
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'

      specify { expect(integrations).to eq([]) }
    end

    context 'with maintainer permissions' do
      let(:current_user) { maintainer }

      before do
        post_graphql(query, current_user: current_user)
      end

      context 'when no extra params given' do
        it_behaves_like 'a working graphql query'

        specify { expect(integrations.size).to eq(2) }

        it 'returns the correct properties of the integrations' do
          expect(integrations).to include(
            a_graphql_entity_for(
              active_http_integration,
              :token, :name, :active, :url,
              'type' => 'HTTP',
              'apiUrl' => nil,
              'payloadExample' => payload_example.to_json,
              'payloadAttributeMappings' => [
                {
                  'fieldName' => 'TITLE',
                  'label' => nil,
                  'path' => %w[alert name],
                  'type' => 'STRING'
                },
                {
                  'fieldName' => 'DESCRIPTION',
                  'label' => 'Description',
                  'path' => %w[alert desc],
                  'type' => 'STRING'
                }
              ],
              'payloadAlertFields' => [
                {
                  'label' => 'alert/name',
                  'path' => %w[alert name],
                  'type' => 'STRING'
                },
                {
                  'label' => 'alert/desc',
                  'path' => %w[alert desc],
                  'type' => 'STRING'
                }
              ]
            ),
            a_graphql_entity_for(
              inactive_http_integration,
              :name, :active, :token, :url,
              'type' => 'HTTP',
              'apiUrl' => nil,
              'payloadExample' => "{}",
              'payloadAttributeMappings' => [],
              'payloadAlertFields' => []
            )
          )
        end
      end

      context 'when HTTP Integration ID is given' do
        let(:params) { { id: global_id_of(inactive_http_integration) } }

        it_behaves_like 'a working graphql query'

        it 'returns the correct properties of the integration' do
          expect(integrations).to contain_exactly a_graphql_entity_for(
            inactive_http_integration,
            :name, :active, :token, :url,
            'type' => 'HTTP',
            'apiUrl' => nil,
            'payloadExample' => "{}",
            'payloadAttributeMappings' => [],
            'payloadAlertFields' => []
          )
        end
      end

      it_behaves_like 'GraphQL query with several integrations requested', graphql_query_name: 'alertManagementHttpIntegrations'
    end
  end

  context 'when authenticated with a granular personal access token' do
    let(:user) { maintainer }
    let(:boundary_object) { project }
    let(:params) { { id: global_id_of(active_http_integration) } }
    let(:fields) { 'nodes { id payloadAttributeMappings { fieldName } payloadAlertFields { label } }' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_http_integration]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project alert_management_http_integrations] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_http_integration] do
      let(:skipped_data_path) do
        [:project, :alert_management_http_integrations, :nodes, 0, :payload_attribute_mappings, 0, :field_name]
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_http_integration] do
      let(:skipped_data_path) do
        [:project, :alert_management_http_integrations, :nodes, 0, :payload_alert_fields, 0, :label]
      end
    end

    context 'with read_project and read_http_integration' do
      let(:pat) do
        create(:granular_pat, user: maintainer, boundary: ::Authz::Boundary.for(project),
          permissions: [:read_project, :read_http_integration].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the integration', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:project, :alert_management_http_integrations, :nodes, :id))
          .to contain_exactly(active_http_integration.to_global_id.to_s)
      end
    end
  end
end
