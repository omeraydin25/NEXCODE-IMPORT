# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Starting a workforce hierarchy sync', feature_category: :value_stream_management do
  include GraphqlHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:group) { create(:group, owners: owner) }
  let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }

  let(:current_user) { owner }
  let(:target_group) { group }
  let(:mutation) do
    graphql_mutation(:workforce_sync_create, { group_path: target_group.full_path }, 'errors')
  end

  let(:mutation_response) { graphql_mutation_response(:workforce_sync_create) }

  subject(:request) { post_graphql_mutation(mutation, current_user: current_user) }

  before do
    stub_licensed_features(workforce_hierarchies: true)
    stub_saas_features(workforce_hierarchies: true)
  end

  shared_examples 'a refused sync' do
    it 'starts nothing and returns a top-level error' do
      expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

      request

      expect_graphql_errors_to_include(/you don't have permission to perform this action/)
    end
  end

  it 'starts a sync' do
    expect(Workforce::SyncHierarchiesWorker).to receive(:perform_async).with(integration.id)

    request

    expect(mutation_response).to eq('errors' => [])
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :create_workforce_sync do
    let(:user) { owner }
    let(:boundary_object) { group }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'when the integration is inactive' do
    before do
      integration.update!(active: false)
    end

    it 'starts nothing and returns the error' do
      expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

      request

      expect(mutation_response).to eq('errors' => ['The Workday integration is not available.'])
    end
  end

  context 'when the group has no Workday integration' do
    let_it_be(:target_group) { create(:group, owners: owner) }

    it 'starts nothing and returns the error' do
      expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

      request

      expect(mutation_response).to eq('errors' => ['The Workday integration is not available.'])
    end
  end

  context 'when the user cannot update the integrations of the group' do
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }

    let(:current_user) { maintainer }

    it_behaves_like 'a refused sync'
  end

  context 'when the user is anonymous' do
    let(:current_user) { nil }

    it_behaves_like 'a refused sync'
  end

  context 'when workforce hierarchies are not licensed' do
    before do
      stub_licensed_features(workforce_hierarchies: false)
    end

    it_behaves_like 'a refused sync'
  end

  context 'when not on GitLab.com' do
    before do
      stub_saas_features(workforce_hierarchies: false)
    end

    it_behaves_like 'a refused sync'
  end

  context 'when the Workday integration feature flag is disabled' do
    before do
      stub_feature_flags(workday_integration: false)
    end

    it_behaves_like 'a refused sync'
  end

  context 'when the group is a subgroup of the tenant' do
    let_it_be(:target_group) { create(:group, parent: group) }

    it_behaves_like 'a refused sync'
  end
end
