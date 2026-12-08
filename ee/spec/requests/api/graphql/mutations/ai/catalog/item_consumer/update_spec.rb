# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Ai::Catalog::ItemConsumer::Update, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers
  include GraphqlHelpers

  let_it_be(:maintainer) { create(:user) }
  let_it_be(:group) { create(:group, maintainers: maintainer) }
  let_it_be(:project) { create(:project, group: group, maintainers: maintainer) }
  let_it_be(:item_project) { create(:project, maintainers: maintainer) }
  let_it_be_with_reload(:item_consumer) { create(:ai_catalog_item_consumer, project: project) }
  let_it_be_with_reload(:group_item_consumer) { create(:ai_catalog_item_consumer, group: group) }
  let_it_be_with_reload(:latest_version) do
    create(:ai_catalog_item_version, :released, item: item_consumer.item, project: item_project)
  end

  let_it_be_with_reload(:group_latest_version) do
    create(:ai_catalog_item_version, :released, item: group_item_consumer.item)
  end

  let(:current_user) { maintainer }
  let(:mutation) do
    graphql_mutation(:ai_catalog_item_consumer_update, params) do
      <<~MUTATION
      errors
      itemConsumer {
        id
        pinnedVersionPrefix
      }
      MUTATION
    end
  end

  let(:mutation_response) { graphql_data_at(:ai_catalog_item_consumer_update) }
  let(:params) do
    {
      id: item_consumer.to_global_id,
      pinned_version_prefix: latest_version.version
    }
  end

  subject(:execute) { post_graphql_mutation(mutation, current_user: current_user) }

  before do
    enable_ai_catalog
  end

  shared_examples 'an authorization failure' do
    it_behaves_like 'a mutation that returns a top-level access error'

    it 'does not update the item consumer' do
      expect { execute }.not_to change { item_consumer.reload.attributes }
    end
  end

  context 'when user is a developer' do
    let(:current_user) { create(:user).tap { |user| project.add_developer(user) } }

    it_behaves_like 'an authorization failure'
  end

  describe 'group-level item consumer' do
    let(:params) do
      {
        id: group_item_consumer.to_global_id,
        pinned_version_prefix: group_latest_version.version
      }
    end

    context 'when user is a developer of the group' do
      let(:current_user) { create(:user).tap { |user| group.add_developer(user) } }

      it_behaves_like 'an authorization failure'
      it 'does not update the group item consumer' do
        expect { execute }.not_to change { group_item_consumer.reload.attributes }
      end
    end

    context 'when user is a maintainer on the group' do
      it_behaves_like 'authorizing granular token permissions for GraphQL', :update_ai_catalog_item_consumer do
        let(:user) { current_user }
        let(:boundary_object) { group }
        let(:authz_mutation) { graphql_mutation(:ai_catalog_item_consumer_update, params, 'errors') }
        let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
      end

      it 'returns a success response' do
        expect { execute }
          .to change { group_item_consumer.reload.pinned_version_prefix }.to(group_latest_version.version)

        expect(graphql_dig_at(mutation_response, :errors)).to be_empty
        expect(graphql_dig_at(mutation_response, :item_consumer)).to match(
          a_graphql_entity_for(group_item_consumer, :pinned_version_prefix)
        )
      end
    end
  end

  describe 'item consumer enabled for all projects in the group' do
    let_it_be_with_reload(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
    let_it_be(:inheritance_latest_version) do
      create(:ai_catalog_flow_version, :released, item: inheritance_consumer.item)
    end

    let(:params) do
      {
        id: inheritance_consumer.to_global_id,
        pinned_version_prefix: inheritance_latest_version.version
      }
    end

    it 'updates the item consumer for a group maintainer' do
      expect { execute }
        .to change { inheritance_consumer.reload.pinned_version_prefix }.to(inheritance_latest_version.version)

      expect(graphql_dig_at(mutation_response, :errors)).to be_empty
    end

    context 'when user is a maintainer of a project in the group only' do
      let(:current_user) { create(:user, maintainer_of: create(:project, group: group)) }

      it_behaves_like 'a mutation that returns a top-level access error'

      it 'does not update the item consumer' do
        expect { execute }.not_to change { inheritance_consumer.reload.attributes }
      end
    end
  end

  context 'when the item consumer does not exist' do
    let(:params) do
      super().merge(
        id: Gitlab::GlobalId.build(model_name: 'Ai::Catalog::ItemConsumer', id: non_existing_record_id)
      )
    end

    it_behaves_like 'an authorization failure'
  end

  context 'when the pinnedVersionPrefix is not a valid version format' do
    let(:params) { super().merge(pinned_version_prefix: '1.1') }

    it_behaves_like 'a mutation that returns top-level errors', errors: [/is not a valid pinned version/]
  end

  context 'when item consumer update fails' do
    before do
      allow_next_instance_of(::Ai::Catalog::ItemConsumers::UpdateService) do |service|
        allow(service).to receive(:item_consumer).and_return(item_consumer)
      end

      allow(item_consumer).to receive(:update).and_return(false)
      item_consumer.errors.add(:base, 'Update failed')
    end

    it 'returns the service error message and item consumer with original attributes' do
      original_version = item_consumer.pinned_version_prefix

      execute

      expect(graphql_dig_at(mutation_response, :item_consumer, :pinned_version_prefix)).to eq(original_version)
      expect(graphql_dig_at(mutation_response, :errors)).to contain_exactly("Update failed")
    end
  end

  context 'when update succeeds' do
    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_ai_catalog_item_consumer do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:authz_mutation) { graphql_mutation(:ai_catalog_item_consumer_update, params, 'errors') }
      let(:request) { post_graphql_mutation(authz_mutation, token: { personal_access_token: pat }) }
    end

    it 'returns a success response' do
      expect { execute }
        .to change { item_consumer.reload.pinned_version_prefix }.to(latest_version.version)

      expect(graphql_dig_at(mutation_response, :errors)).to be_empty
      expect(graphql_dig_at(mutation_response, :item_consumer)).to match(
        a_graphql_entity_for(item_consumer, :pinned_version_prefix)
      )
    end
  end

  context 'when using the pinned_version argument' do
    let(:params) do
      {
        id: item_consumer.to_global_id,
        pinned_version: latest_version.version
      }
    end

    it 'updates the pinned_version_prefix on the record' do
      expect { execute }
        .to change { item_consumer.reload.pinned_version_prefix }.to(latest_version.version)

      expect(graphql_dig_at(mutation_response, :errors)).to be_empty
    end
  end

  context 'when both pinned_version and pinned_version_prefix are provided' do
    let(:params) do
      {
        id: item_consumer.to_global_id,
        pinned_version: latest_version.version,
        pinned_version_prefix: latest_version.version
      }
    end

    it 'returns a top-level validation error and does not update the record' do
      expect { execute }.not_to change { item_consumer.reload.pinned_version_prefix }

      expect(graphql_errors.pluck('message'))
        .to include("Only one of [pinnedVersion, pinnedVersionPrefix] arguments is allowed at the same time.")
    end
  end

  context 'when neither pinned_version nor pinned_version_prefix is provided' do
    let(:params) do
      { id: item_consumer.to_global_id }
    end

    it 'returns a top-level validation error and does not update the record' do
      expect { execute }.not_to change { item_consumer.reload.pinned_version_prefix }

      expect(graphql_errors.pluck('message'))
        .to include("At least one of [pinnedVersion, pinnedVersionPrefix, variables] arguments is required.")
    end
  end

  describe 'variables' do
    let_it_be_with_reload(:flow_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: project) }

    let(:mutation) do
      graphql_mutation(:ai_catalog_item_consumer_update, params) do
        <<~MUTATION
        errors
        itemConsumer {
          id
          variables { id key masked value createdAt updatedAt }
        }
        MUTATION
      end
    end

    let(:variables_response) { mutation_response.dig('itemConsumer', 'variables') }

    context 'when creating variables' do
      let(:params) do
        {
          id: flow_consumer.to_global_id,
          variables: [
            { key: 'API_TOKEN', value: 'secret-value-1' },
            { key: 'PLAIN', value: 'plain value', masked: false }
          ]
        }
      end

      it 'creates them and returns keys without values' do
        expect { execute }.to change { flow_consumer.variables.count }.by(2)

        expect(mutation_response['errors']).to be_empty
        expect(variables_response).to match_array([
          a_hash_including('key' => 'API_TOKEN', 'masked' => true, 'value' => nil),
          a_hash_including('key' => 'PLAIN', 'masked' => false, 'value' => 'plain value')
        ])
        expect(variables_response).to all(include('createdAt' => be_present, 'updatedAt' => be_present))
        expect(response.body).not_to include('secret-value-1')
        expect(flow_consumer.variables.find_by(key: 'API_TOKEN').value).to eq('secret-value-1')
      end

      context 'when the value cannot be masked' do
        let(:params) do
          { id: flow_consumer.to_global_id, variables: [{ key: 'API_TOKEN', value: 'short' }] }
        end

        it 'returns a validation error' do
          expect { execute }.not_to change { flow_consumer.variables.count }

          expect(mutation_response['errors'].join)
            .to include('Variables value cannot be masked because it must have at least 8 characters')
        end
      end

      context 'when the item is not a flow' do
        let(:params) do
          { id: item_consumer.to_global_id, variables: [{ key: 'API_TOKEN', value: 'secret-value-1' }] }
        end

        it 'returns an error' do
          execute

          expect(mutation_response['errors']).to include('Variables can only be set on a flow')
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_flow_variables: false)
        end

        it 'returns an error' do
          execute

          expect(mutation_response['errors']).to include('Flow variables are not available')
        end
      end

      context 'when the user is a developer' do
        let(:current_user) { create(:user).tap { |user| project.add_developer(user) } }

        it_behaves_like 'a mutation that returns a top-level access error'
      end
    end

    context 'when updating and deleting variables' do
      let_it_be(:existing) do
        create(:ai_catalog_item_consumer_variable, item_consumer: flow_consumer, key: 'OLD', value: 'old-secret-1')
      end

      let_it_be(:doomed) { create(:ai_catalog_item_consumer_variable, item_consumer: flow_consumer, key: 'DOOMED') }

      let(:params) do
        {
          id: flow_consumer.to_global_id,
          variables: [
            { id: existing.to_global_id, value: 'new-secret-1' },
            { id: doomed.to_global_id, destroy: true }
          ]
        }
      end

      it 'updates the value and deletes the other variable' do
        expect { execute }.to change { flow_consumer.variables.count }.by(-1)

        expect(existing.reload.value).to eq('new-secret-1')
        expect(variables_response.pluck('key')).to eq(['OLD'])
      end

      context 'when the id belongs to another item consumer' do
        let_it_be(:foreign) { create(:ai_catalog_item_consumer_variable) }

        let(:params) do
          { id: flow_consumer.to_global_id, variables: [{ id: foreign.to_global_id, value: 'new-secret-1' }] }
        end

        it 'returns an error and changes nothing' do
          expect { execute }.not_to change { foreign.reload.value }

          expect(graphql_errors).to be_nil
          expect(mutation_response['errors']).to include('Variable not found')
        end
      end
    end

    context 'when variables is null alongside another argument' do
      let(:params) { { id: item_consumer.to_global_id, pinned_version: latest_version.version, variables: nil } }

      it 'returns an argument error instead of an internal error' do
        execute

        expect(graphql_errors.pluck('message')).to contain_exactly("variables can't be null")
      end
    end

    context 'when the request lists more variables than the limit' do
      let(:params) do
        variables = Array.new(::Ai::Catalog::ItemConsumerVariable::MAX_VARIABLES_PER_CONSUMER + 1) do |i|
          { key: "VAR_#{i}", value: 'secret-value-1' }
        end

        { id: flow_consumer.to_global_id, variables: variables }
      end

      it 'returns an argument error and creates nothing' do
        expect { execute }.not_to change { flow_consumer.variables.count }

        expect(graphql_errors.pluck('message').join).to match(/variables is too long \(maximum is 20\)/)
      end
    end

    context 'when a masked variable is made visible without a new value' do
      let_it_be(:masked) { create(:ai_catalog_item_consumer_variable, item_consumer: flow_consumer, key: 'SECRET') }

      let(:params) { { id: flow_consumer.to_global_id, variables: [{ id: masked.to_global_id, masked: false }] } }

      it 'returns an error and keeps the variable masked' do
        expect { execute }.not_to change { masked.reload.masked }

        expect(mutation_response['errors'])
          .to include('Variables value must be entered again to make the variable visible')
      end
    end

    context 'when the flow would have more variables than the limit' do
      before do
        stub_const('Ai::Catalog::ItemConsumerVariable::MAX_VARIABLES_PER_CONSUMER', 2)
        create(:ai_catalog_item_consumer_variable, item_consumer: flow_consumer)
      end

      let(:params) do
        {
          id: flow_consumer.to_global_id,
          variables: [{ key: 'ONE_MORE', value: 'secret-value-1' }, { key: 'TWO_MORE', value: 'secret-value-2' }]
        }
      end

      it 'returns an error and creates nothing' do
        expect { execute }.not_to change { flow_consumer.variables.count }

        expect(mutation_response['errors']).to include('Variables cannot be more than 2 per flow')
      end

      context 'when one is deleted in the same request' do
        let(:params) do
          {
            id: flow_consumer.to_global_id,
            variables: [
              { id: flow_consumer.variables.first.to_global_id, destroy: true },
              { key: 'ONE_MORE', value: 'secret-value-1' },
              { key: 'TWO_MORE', value: 'secret-value-2' }
            ]
          }
        end

        it 'stays within the limit' do
          expect { execute }.to change { flow_consumer.variables.count }.from(1).to(2)

          expect(mutation_response['errors']).to be_empty
        end
      end
    end

    context 'when two new variables share a key' do
      let(:params) do
        {
          id: flow_consumer.to_global_id,
          variables: [{ key: 'DUP', value: 'secret-value-1' }, { key: 'DUP', value: 'secret-value-2' }]
        }
      end

      it 'returns a validation error and creates nothing' do
        expect { execute }.not_to change { flow_consumer.variables.count }

        expect(graphql_errors).to be_nil
        expect(mutation_response['errors']).to include('Variables key is already used by a variable of this flow')
      end
    end
  end
end
