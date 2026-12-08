# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::TimeTracking::TimelogCategory::Create, feature_category: :team_planning do
  include GraphqlHelpers

  let_it_be(:maintainer) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project) }

  let(:mutation) { graphql_mutation(:timelog_category_create, params) }
  let(:name) { 'Name' }
  let(:description) { 'Description' }
  let(:params) do
    {
      namespace_id: group.to_global_id,
      name: name,
      description: description
    }
  end

  subject(:mutate!) { post_graphql_mutation(mutation, current_user: current_user) }

  def mutation_response
    graphql_mutation_response(:timelog_category_create)
  end

  before_all do
    group.add_maintainer(maintainer)
    project.add_maintainer(maintainer)
  end

  specify { expect(described_class).to require_graphql_authorizations(:create_timelog_category) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', :create_timelog_category do
    let(:user) { maintainer }
    let(:boundary_object) { group }
    let(:params) { { namespace_id: group.to_global_id, name: name, description: description } }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :create_timelog_category do
    let(:user) { maintainer }
    let(:boundary_object) { project }
    let(:params) { { namespace_id: project.project_namespace.to_global_id, name: name, description: description } }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'when the user has permission' do
    let(:current_user) { maintainer }

    context 'when the params are invalid' do
      let(:name) { nil }

      it 'returns the validation error' do
        mutate!

        expect(graphql_errors.to_s).to include('provided invalid value for name (Expected value to not be null)')
      end
    end

    it 'creates a timelog category' do
      expect { mutate! }.to change { TimeTracking::TimelogCategory.count }.by(1)
    end

    it 'returns the new timelog category' do
      mutate!

      expect(graphql_data_at(:timelog_category_create, :timelog_category)).to match a_hash_including(
        'name' => name,
        'namespace' => a_hash_including('id' => group.to_global_id.to_s),
        'description' => description
      )
    end
  end
end
