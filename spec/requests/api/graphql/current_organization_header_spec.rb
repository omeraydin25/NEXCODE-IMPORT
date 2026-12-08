# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'X-GitLab-Organization-ID header on GraphQL', :without_current_organization, feature_category: :organization do
  include GraphqlHelpers

  let_it_be(:user_organization) { create(:organization) }
  let_it_be(:header_organization) { create(:organization) }
  let_it_be(:user) { create(:user, organization: user_organization) }

  let(:query) { graphql_query_for(:current_user, {}, 'id') }
  let(:headers) { {} }

  subject(:execute) { post_graphql(query, current_user: user, headers: headers) }

  def expect_current_organization(organization)
    expect(::Current).to receive(:organization=).with(organization).and_call_original
  end

  context 'without the header' do
    it 'falls back to the user organization' do
      expect_current_organization(user_organization)

      execute

      expect(response).to have_gitlab_http_status(:ok)
      expect(graphql_data_at(:current_user, :id)).to eq(user.to_global_id.to_s)
    end
  end

  context 'when the header names an organization' do
    let(:headers) { { 'X-GitLab-Organization-ID' => header_organization.id.to_s } }

    it 'uses that organization' do
      expect_current_organization(header_organization)

      execute

      expect(response).to have_gitlab_http_status(:ok)
      expect(graphql_data_at(:current_user, :id)).to eq(user.to_global_id.to_s)
    end
  end

  context 'when the header names a private organization the user does not belong to' do
    let_it_be(:private_organization) { create(:organization, :private) }
    let(:headers) { { 'X-GitLab-Organization-ID' => private_organization.id.to_s } }

    it 'still uses that organization' do
      expect_current_organization(private_organization)

      execute

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  shared_examples 'refuses the request' do
    it 'returns a GraphQL error without falling back to the user organization' do
      expect(::Current).not_to receive(:organization=)

      execute

      expect(response).to have_gitlab_http_status(:not_found)
      expect(json_response['errors']).to contain_exactly(
        a_hash_including('message' => 'X-GitLab-Organization-ID matches no organization')
      )
      expect(json_response['data']).to be_nil
    end
  end

  context 'when the header names no organization' do
    let(:headers) { { 'X-GitLab-Organization-ID' => non_existing_record_id.to_s } }

    it_behaves_like 'refuses the request'

    context 'for a mutation' do
      let(:mutation) { graphql_mutation(:echo_create, { messages: ['hello'] }, 'echoes') }

      subject(:execute) do
        post_graphql(mutation.query, current_user: user, variables: mutation.variables, headers: headers)
      end

      it_behaves_like 'refuses the request'
    end

    context 'for an anonymous request' do
      subject(:execute) { post_graphql(query, headers: headers) }

      it_behaves_like 'refuses the request'
    end
  end

  context 'when the header is malformed' do
    let(:headers) { { 'X-GitLab-Organization-ID' => 'abc' } }

    it_behaves_like 'refuses the request'
  end
end
