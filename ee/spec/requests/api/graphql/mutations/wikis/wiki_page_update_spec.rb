# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Update a group wiki page', feature_category: :wiki do
  include GraphqlHelpers

  before do
    stub_licensed_features(group_wikis: true)
  end

  let_it_be(:user) { create(:user) }

  let_it_be_with_reload(:project) do
    create(:project, :private, :wiki_repo, developers: user)
  end

  let_it_be_with_reload(:group) do
    group = create(:group, owners: user)
    group.create_wiki
    group
  end

  let(:page) do
    create(
      :wiki_page,
      wiki: group.wiki,
      title: generate(:wiki_page_title),
      content: 'Original group content'
    )
  end

  let(:current_user) { user }
  let(:updated_title) { generate(:wiki_page_title) }

  let(:input) do
    {
      namespace_id: group.to_gid.to_s,
      slug: page.slug,
      title: updated_title,
      content: 'Updated group content'
    }
  end

  let(:mutation) do
    graphql_mutation(
      :wiki_page_update,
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

  let(:mutation_response) { graphql_mutation_response(:wiki_page_update) }

  subject(:request) { post_graphql_mutation(mutation, current_user: current_user) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', :update_wiki do
    let(:boundary_object) { group }
    let(:request) do
      post_graphql_mutation(mutation, token: { personal_access_token: pat })
    end
  end

  describe 'successful update' do
    it 'updates and returns the group wiki page' do
      request

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
      expect(mutation_response['wikiPage']).to include(
        'title' => updated_title,
        'content' => 'Updated group content'
      )
    end

    context 'when only content is provided' do
      let(:input) do
        {
          namespace_id: group.to_gid.to_s,
          slug: page.slug,
          content: 'Updated group content only'
        }
      end

      it 'updates the content' do
        request

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(mutation_response['wikiPage']['content']).to eq('Updated group content only')
      end
    end

    context 'when only title is provided' do
      let(:input) do
        {
          namespace_id: group.to_gid.to_s,
          slug: page.slug,
          title: updated_title
        }
      end

      it 'updates the title' do
        request

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(mutation_response['wikiPage']['title']).to eq(updated_title)
      end
    end

    context 'when format is provided' do
      let(:input) do
        {
          namespace_id: group.to_gid.to_s,
          slug: page.slug,
          format: 'RDOC'
        }
      end

      it 'updates the group wiki page format' do
        request

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(group.wiki.find_page(page.slug).format.to_s).to eq('rdoc')
      end
    end
  end

  context 'when neither project_id nor namespace_id is provided' do
    let(:input) do
      {
        slug: page.slug,
        title: updated_title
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
        slug: page.slug,
        title: updated_title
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
        slug: page.slug,
        title: updated_title
      }
    end

    it_behaves_like 'a mutation that returns top-level errors',
      errors: [Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR]
  end

  context 'when no update argument is provided' do
    let(:input) do
      {
        namespace_id: group.to_gid.to_s,
        slug: page.slug
      }
    end

    it 'returns an argument error' do
      request

      expect(graphql_errors.first['message']).to include(
        'At least one of `title`, `content`, or `format` must be provided.'
      )
    end
  end

  context 'when the page does not exist' do
    let(:input) do
      {
        namespace_id: group.to_gid.to_s,
        slug: 'does-not-exist',
        title: updated_title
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
