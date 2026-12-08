# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Create a wiki page', feature_category: :wiki do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :private, :wiki_repo, developers: user) }

  let(:current_user) { user }
  let(:title) { generate(:wiki_page_title) }

  let(:input) do
    {
      project_id: project.to_gid.to_s,
      title: title,
      content: 'Wiki page content'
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
    let(:boundary_object) { project }
    let(:request) do
      post_graphql_mutation(mutation, token: { personal_access_token: pat })
    end
  end

  describe 'successful creation' do
    it 'creates and returns the wiki page' do
      request

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
      expect(mutation_response['wikiPage']).to include(
        'title' => title,
        'content' => 'Wiki page content'
      )
    end

    context 'when format is provided' do
      let(:format_title) { generate(:wiki_page_title) }
      let(:input) do
        {
          project_id: project.to_gid.to_s,
          title: format_title,
          content: 'Wiki page content',
          format: 'RDOC'
        }
      end

      it 'creates the wiki page with the requested format' do
        request

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(project.wiki.find_page(format_title).format.to_s).to eq('rdoc')
      end
    end
  end

  context 'when project_id is not provided', unless: Gitlab.ee? do
    let(:input) do
      {
        title: title,
        content: 'Wiki page content'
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
        title: title,
        content: 'Wiki page content'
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

  context 'when the service returns an error' do
    let(:input) do
      {
        project_id: project.to_gid.to_s,
        title: title,
        content: 'some content'
      }
    end

    before do
      allow_next_instance_of(WikiPages::CreateService) do |service|
        allow(service).to receive(:execute).and_return(
          ServiceResponse.error(message: 'something went wrong')
        )
      end
    end

    it 'returns the errors and no wiki page' do
      request

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['wikiPage']).to be_nil
      expect(mutation_response['errors']).not_to be_empty
    end
  end
end
