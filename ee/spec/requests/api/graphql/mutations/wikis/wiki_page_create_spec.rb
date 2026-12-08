# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Create a wiki page', feature_category: :wiki do
  include GraphqlHelpers

  before do
    stub_licensed_features(group_wikis: true)
  end

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :private, :wiki_repo, developers: user) }
  let_it_be_with_reload(:group) do
    group = create(:group, owners: user)
    group.create_wiki
    group
  end

  let(:current_user) { user }
  let(:title) { generate(:wiki_page_title) }

  let(:input) do
    {
      namespace_id: group.to_gid.to_s,
      title: title,
      content: 'Group wiki page content'
    }
  end

  let(:mutation) do
    graphql_mutation(
      :wiki_page_create,
      input,
      <<~FIELDS
        wikiPage {
          id
          slug
          title
          content
        }
        errors
      FIELDS
    )
  end

  let(:mutation_response) { graphql_mutation_response(:wiki_page_create) }

  subject(:request) { post_graphql_mutation(mutation, current_user: current_user) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', :create_wiki do
    let(:boundary_object) { group }
    let(:request) do
      post_graphql_mutation(mutation, token: { personal_access_token: pat })
    end
  end

  describe 'successful creation' do
    it 'creates and returns the group wiki page' do
      request

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
      expect(mutation_response['wikiPage']).to include(
        'title' => title,
        'content' => 'Group wiki page content'
      )
    end
  end

  context 'when neither project_id nor namespace_id is provided' do
    let(:input) do
      {
        title: title,
        content: 'Group wiki page content'
      }
    end

    it 'returns a top-level GraphQL validation error' do
      request

      expect(graphql_errors).not_to be_empty
    end
  end

  context 'when both project_id and namespace_id are provided' do
    let(:input) do
      {
        project_id: project.to_gid.to_s,
        namespace_id: group.to_gid.to_s,
        title: title,
        content: 'Group wiki page content'
      }
    end

    it 'returns a top-level GraphQL validation error' do
      request

      expect(graphql_errors).not_to be_empty
    end
  end

  context 'when the group does not exist' do
    let(:input) do
      {
        namespace_id: Gitlab::GlobalId.build(
          model_name: 'Group',
          id: non_existing_record_id
        ).to_s,
        title: title,
        content: 'Group wiki page content'
      }
    end

    it 'returns a resource not available error' do
      request

      expect(graphql_errors).to include(
        a_hash_including(
          'message' => Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR
        )
      )
    end
  end

  context 'when the user does not have permission' do
    let(:current_user) { create(:user) }

    it_behaves_like 'a mutation that returns top-level errors',
      errors: [Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR]
  end
end
