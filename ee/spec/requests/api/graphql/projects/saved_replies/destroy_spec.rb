# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Destroy project saved reply', feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user, maintainer_of: project) }
  let_it_be(:saved_reply) { create(:project_saved_reply, project: project) }

  let(:input) { { id: saved_reply.to_global_id } }

  let(:mutation) { graphql_mutation(:project_saved_reply_destroy, input) }
  let(:mutation_response) { graphql_mutation_response(:project_saved_reply_destroy) }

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

    it 'deletes the saved reply' do
      expect do
        post_graphql_mutation(mutation, current_user: current_user)
      end.to change { ::Projects::SavedReply.count }.by(-1)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :delete_saved_reply do
      let(:user) { current_user }
      let(:boundary_object) { project }
      let(:saved_reply) { create(:project_saved_reply, project: project) }
      let(:mutation) { graphql_mutation(:project_saved_reply_destroy, input, 'errors') }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when a granular token destroys the saved reply' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: %w[delete_saved_reply read_saved_reply])
      end

      it 'returns the saved reply', :aggregate_failures do
        post_graphql_mutation(mutation, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(mutation_response['savedReply']).to include('id' => saved_reply.to_global_id.to_s)
      end
    end
  end
end
