# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Destroy a wiki page', feature_category: :wiki do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }

  let_it_be_with_reload(:project) do
    create(:project, :private, :wiki_repo, maintainers: user)
  end

  let(:page) do
    create(
      :wiki_page,
      wiki: project.wiki,
      title: generate(:wiki_page_title),
      content: 'Content'
    )
  end

  let(:current_user) { user }

  let(:input) do
    {
      project_id: project.to_gid.to_s,
      slug: page.slug
    }
  end

  let(:mutation) do
    graphql_mutation(
      :wiki_page_destroy,
      input,
      'errors'
    )
  end

  let(:mutation_response) { graphql_mutation_response(:wiki_page_destroy) }

  subject(:request) { post_graphql_mutation(mutation, current_user: current_user) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', :delete_wiki do
    let(:boundary_object) { project }
    let(:request) do
      post_graphql_mutation(mutation, token: { personal_access_token: pat })
    end
  end

  describe 'successful deletion' do
    it 'deletes the wiki page' do
      request

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
      expect(project.wiki.find_page(page.slug)).to be_nil
    end
  end

  context 'when project_id is not provided', unless: Gitlab.ee? do
    let(:input) do
      {
        slug: page.slug
      }
    end

    it 'returns a resource not available error' do
      request

      expect(graphql_errors).to include(
        a_hash_including('message' => Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      )
    end
  end

  context 'when the project does not exist' do
    let(:input) do
      {
        project_id: Gitlab::GlobalId.build(
          model_name: 'Project',
          id: non_existing_record_id
        ).to_s,
        slug: page.slug
      }
    end

    it_behaves_like 'a mutation that returns top-level errors',
      errors: [Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR]
  end

  context 'when the page does not exist' do
    let(:input) do
      {
        project_id: project.to_gid.to_s,
        slug: 'does-not-exist'
      }
    end

    it_behaves_like 'a mutation that returns top-level errors',
      errors: [Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR]
  end

  context 'when the user does not have permission' do
    let(:current_user) { create(:user) }

    it_behaves_like 'a mutation that returns top-level errors',
      errors: [Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR]
  end
end
