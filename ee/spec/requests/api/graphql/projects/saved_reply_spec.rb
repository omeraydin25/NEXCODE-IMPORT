# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Project saved reply', feature_category: :code_review_workflow do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: user) }
  let_it_be(:saved_reply) { create(:project_saved_reply, project: project) }
  let(:current_user) { user }

  let(:query) do
    <<~QUERY
      query projectSavedReplies($projectPath: ID!, $savedReplyId: ProjectsSavedReplyID!) {
        project(fullPath: $projectPath) {
          id
          savedReply(id: $savedReplyId) {
            id
            name
            content
          }
        }
      }
    QUERY
  end

  subject(:post_query) do
    post_graphql(
      query,
      current_user: current_user,
      variables: {
        projectPath: project.full_path,
        saved_reply_id: saved_reply.to_global_id
      }
    )
  end

  context 'when license is invalid' do
    before do
      stub_licensed_features(project_saved_replies: false)
    end

    it 'returns null' do
      post_query

      expect(saved_reply_graphl_response).to be_nil
    end
  end

  context 'when license is valid' do
    before do
      stub_licensed_features(project_saved_replies: true)
    end

    it 'returns project saved reply' do
      post_query

      expect(saved_reply_graphl_response).to match(a_graphql_entity_for(saved_reply, :name, :content))
    end
  end

  context 'when current user is not a member of the project' do
    let_it_be(:non_member) { create(:user) }
    let(:current_user) { non_member }

    before do
      stub_licensed_features(project_saved_replies: true)
    end

    it 'returns project saved reply' do
      post_query

      expect(saved_reply_graphl_response).to be_nil
    end
  end

  describe 'granular PAT authorization' do
    let(:boundary_object) { project }
    let(:request) do
      post_graphql(query, token: { personal_access_token: pat },
        variables: { projectPath: project.full_path, saved_reply_id: saved_reply.to_global_id })
    end

    let(:reader_pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
        permissions: %w[read_project read_saved_reply])
    end

    before do
      stub_licensed_features(project_saved_replies: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_saved_reply]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project saved_reply] }
    end

    context 'when a granular token reads the project and its saved replies' do
      let(:pat) { reader_pat }

      it 'returns the saved reply', :aggregate_failures do
        request

        expect(graphql_errors).to be_nil
        expect(saved_reply_graphl_response).to match(a_graphql_entity_for(saved_reply, :name, :content))
      end
    end

    context 'with the saved replies of the project' do
      let(:query) do
        graphql_query_for(:project, { full_path: project.full_path }, 'savedReplies { nodes { id name } }')
      end

      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { %i[project saved_replies] }
      end

      context 'when a granular token reads the project and its saved replies' do
        let(:pat) { reader_pat }

        it 'returns the saved replies', :aggregate_failures do
          request

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :saved_replies, :nodes))
            .to contain_exactly(a_graphql_entity_for(saved_reply, :name))
        end
      end
    end
  end

  def saved_reply_graphl_response
    graphql_dig_at(graphql_data, :project, :saved_reply)
  end
end
