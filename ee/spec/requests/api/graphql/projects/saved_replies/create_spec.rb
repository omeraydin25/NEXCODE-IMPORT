# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Create project saved reply', feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user, maintainer_of: project) }

  let(:input) { { project_id: project.to_global_id, name: 'Test name', content: 'Test content' } }

  let(:mutation) { graphql_mutation(:project_saved_reply_create, input) }
  let(:mutation_response) { graphql_mutation_response(:project_saved_reply_create) }

  context 'when license is invalid' do
    before do
      stub_licensed_features(project_saved_replies: false)
    end

    it 'returns null' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response).to be_nil
    end
  end

  context 'when license is valid' do
    before do
      stub_licensed_features(project_saved_replies: true)
    end

    it 'creates a saved reply' do
      expect do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response['savedReply']).to include(
          'name' => 'Test name',
          'content' => 'Test content'
        )
      end.to change { ::Projects::SavedReply.count }.by(1)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_saved_reply do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:mutation) { graphql_mutation(:project_saved_reply_create, input, 'errors') }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when a granular token creates the saved reply' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[create_saved_reply read_saved_reply])
      end

      it 'returns the saved reply', :aggregate_failures do
        post_graphql_mutation(mutation, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(mutation_response['savedReply']).to include('name' => 'Test name', 'content' => 'Test content')
      end
    end

    context 'when saved reply exists' do
      let_it_be(:saved_reply) { create(:project_saved_reply, project: project, name: 'Test name') }

      it_behaves_like 'a mutation that returns errors in the response', errors: ["Name has already been taken"]
    end
  end
end
