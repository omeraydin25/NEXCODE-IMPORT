# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Analytics::DevopsAdoption::EnabledNamespaces::Enable, feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:display_group) { create(:group, name: 'aaaa') }
  let_it_be(:group) { create(:group, name: 'bbbb', parent: display_group) }

  let_it_be(:reporter) do
    create(:user).tap do |u|
      group.add_reporter(u)
      display_group.add_reporter(u)
    end
  end

  let(:current_user) { reporter }

  let(:variables) { { namespace_id: group.to_gid.to_s, display_namespace_id: display_group.to_gid.to_s } }

  let(:mutation) do
    graphql_mutation(:enable_devops_adoption_namespace, variables) do
      <<-QL.strip_heredoc
        clientMutationId
        errors
        enabledNamespace {
          id
          namespace {
            name
          }
          displayNamespace {
            name
          }
        }
      QL
    end
  end

  def mutation_response
    graphql_mutation_response(:enable_devops_adoption_namespace)
  end

  before do
    stub_licensed_features(group_level_devops_adoption: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :enable_devops_adoption do
    let(:user) { reporter }
    let(:boundary_object) { group }
    let(:mutation) do
      graphql_mutation(:enable_devops_adoption_namespace, variables) do
        <<-QL.strip_heredoc
          errors
          enabledNamespace { id }
        QL
      end
    end

    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'when the token also holds read_devops_adoption' do
    let(:variables) { { namespace_id: display_group.to_gid.to_s, display_namespace_id: display_group.to_gid.to_s } }
    let(:pat) do
      create(:granular_pat, user: reporter, boundary: ::Authz::Boundary.for(display_group),
        permissions: %w[enable_devops_adoption read_devops_adoption])
    end

    it 'returns the enabled namespace' do
      post_graphql_mutation(mutation, token: { personal_access_token: pat })

      expect(mutation_response.dig('enabledNamespace', 'id')).to be_present
    end
  end

  context 'when the user cannot manage enabled_namespaces' do
    let(:current_user) { create(:user) }

    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'when the feature is not available' do
    before do
      stub_licensed_features(group_level_devops_adoption: false)
    end

    it_behaves_like 'a mutation that returns a top-level access error'
  end

  context 'when the namespace is in another isolated organization', :enable_admin_mode do
    let_it_be(:isolated_group) { create(:group, name: 'iiii', organization: create(:organization, :isolated)) }

    let(:current_user) { create(:admin) }
    let(:variables) { { namespace_id: isolated_group.to_gid.to_s, display_namespace_id: display_group.to_gid.to_s } }

    it 'returns the validation error and creates nothing', :aggregate_failures do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['errors'])
        .to contain_exactly('Namespace must be in the same organization as the display namespace')
      expect(mutation_response['enabledNamespace']).to be_nil
      expect(::Analytics::DevopsAdoption::EnabledNamespace.for_namespaces(isolated_group)).to be_empty
    end
  end

  it 'creates the enabled_namespace with the group', :aggregate_failures do
    post_graphql_mutation(mutation, current_user: current_user)

    expect(mutation_response['errors']).to be_empty

    enabled_namespace = mutation_response['enabledNamespace']
    expect(enabled_namespace['namespace']['name']).to eq('bbbb')
    expect(enabled_namespace['displayNamespace']['name']).to eq('aaaa')
    expect(::Analytics::DevopsAdoption::EnabledNamespace.joins(:namespace).where(namespaces: { name: 'bbbb' }).count).to eq(1)
  end

  context 'when the display namespace has reached the enabled namespaces limit' do
    before do
      stub_const(
        'Analytics::DevopsAdoption::EnabledNamespaces::CreateService::MAX_ENABLED_NAMESPACES_PER_DISPLAY_NAMESPACE', 1
      )
      create(:devops_adoption_enabled_namespace, display_namespace: display_group)
    end

    it 'returns the limit error without creating the enabled_namespace', :aggregate_failures do
      expect { post_graphql_mutation(mutation, current_user: current_user) }
        .not_to change { ::Analytics::DevopsAdoption::EnabledNamespace.count }

      expect(mutation_response['errors'])
        .to contain_exactly(format(
          n_(
            'Display namespace has reached the limit of %{limit} enabled namespace',
            'Display namespace has reached the limit of %{limit} enabled namespaces',
            1
          ),
          limit: 1
        ))
      expect(mutation_response['enabledNamespace']).to be_nil
    end
  end
end
