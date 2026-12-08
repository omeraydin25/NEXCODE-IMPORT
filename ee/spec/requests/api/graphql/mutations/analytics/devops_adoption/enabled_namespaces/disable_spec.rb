# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Analytics::DevopsAdoption::EnabledNamespaces::Disable, feature_category: :devops_reports do
  include GraphqlHelpers

  let_it_be(:display_group) { create :group }
  let_it_be(:group) { create :group, parent: display_group }
  let_it_be(:reporter) do
    create(:user).tap do |u|
      display_group.add_reporter(u)
      group.add_reporter(u)
    end
  end

  let(:current_user) { reporter }
  let!(:enabled_namespace) { create(:devops_adoption_enabled_namespace, namespace: group, display_namespace: display_group) }

  let(:variables) { { id: enabled_namespace.to_gid.to_s } }

  let(:mutation) do
    graphql_mutation(:disable_devops_adoption_namespace, variables) do
      <<~QL
        clientMutationId
        errors
      QL
    end
  end

  before do
    stub_licensed_features(group_level_devops_adoption: true)
  end

  def mutation_response
    graphql_mutation_response(:disable_devops_adoption_namespace)
  end

  context 'with a granular token' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :delete_devops_adoption do
      let(:user) { reporter }
      let(:boundary_object) { display_group }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when an enabled namespace belongs to a group the token does not cover' do
      let_it_be(:other_group) { create(:group, reporters: reporter) }
      let!(:other_enabled_namespace) do
        create(:devops_adoption_enabled_namespace, namespace: other_group, display_namespace: other_group)
      end

      let(:variables) { { id: [enabled_namespace.to_gid.to_s, other_enabled_namespace.to_gid.to_s] } }

      let(:pat) do
        create(:granular_pat, user: reporter, boundary: ::Authz::Boundary.for(display_group),
          permissions: ::Authz::PermissionGroups::Assignable.preferred_for_permission(:delete_devops_adoption).name)
      end

      it 'returns an access error and disables no namespace', :aggregate_failures do
        expect { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          .not_to change { ::Analytics::DevopsAdoption::EnabledNamespace.count }

        expect_graphql_errors_to_include(/requires a fine-grained personal access token/)
      end
    end

    context 'when the display namespace is a group the token does not cover' do
      let(:pat) do
        create(:granular_pat, user: reporter, boundary: ::Authz::Boundary.for(group),
          permissions: ::Authz::PermissionGroups::Assignable.preferred_for_permission(:delete_devops_adoption).name)
      end

      it 'returns an access error and disables no namespace', :aggregate_failures do
        expect { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          .not_to change { ::Analytics::DevopsAdoption::EnabledNamespace.count }

        expect_graphql_errors_to_include(/requires a fine-grained personal access token/)
      end
    end
  end

  context 'when the enabled namespace is instance-level', :enable_admin_mode do
    let_it_be(:admin) { create(:admin) }

    let!(:enabled_namespace) { create(:devops_adoption_enabled_namespace, namespace: group, display_namespace: nil) }

    before do
      stub_licensed_features(group_level_devops_adoption: true, instance_level_devops_adoption: true)
    end

    context 'with a granular token' do
      let(:pat) do
        create(:granular_pat, user: admin, boundary: ::Authz::Boundary.for(group),
          permissions: ::Authz::PermissionGroups::Assignable.preferred_for_permission(:delete_devops_adoption).name)
      end

      it 'returns an access error and disables no namespace', :aggregate_failures do
        expect { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          .not_to change { ::Analytics::DevopsAdoption::EnabledNamespace.count }

        expect_graphql_errors_to_include(/you don't have permission to perform this action/)
      end
    end

    context 'with a legacy personal access token' do
      let(:pat) { create(:personal_access_token, user: admin) }

      it 'disables the namespace' do
        expect { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          .to change { ::Analytics::DevopsAdoption::EnabledNamespace.count }.by(-1)
      end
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

  it 'deletes the enabled_namespace' do
    post_graphql_mutation(mutation, current_user: current_user)

    expect(mutation_response['errors']).to be_empty
    expect(::Analytics::DevopsAdoption::EnabledNamespace.find_by_id(enabled_namespace.id)).to be_nil
  end

  context 'with bulk ids' do
    let!(:enabled_namespace2) { create(:devops_adoption_enabled_namespace) }
    let!(:enabled_namespace3) { create(:devops_adoption_enabled_namespace) }

    let(:variables) { { id: [enabled_namespace.to_gid.to_s, enabled_namespace2.to_gid.to_s] } }

    before do
      enabled_namespace2.namespace.add_reporter(current_user)
      enabled_namespace2.display_namespace.add_reporter(current_user)
      enabled_namespace3.namespace.add_reporter(current_user)
      enabled_namespace3.display_namespace.add_reporter(current_user)
    end

    it 'deletes the enabled_namespaces specified for deletion' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['errors']).to be_empty
      expect(::Analytics::DevopsAdoption::EnabledNamespace.where(id: [enabled_namespace.id, enabled_namespace2.id, enabled_namespace3.id]))
        .to match_array([enabled_namespace3])
    end
  end
end
