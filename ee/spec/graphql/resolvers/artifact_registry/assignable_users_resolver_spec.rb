# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::ArtifactRegistry::AssignableUsersResolver, feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:organization_owner) { create(:organization_owner, organization: organization) }
  let_it_be(:free_user) { create(:user, organizations: [], name: 'Searchable Free') }
  let_it_be(:free_organization_user) { create(:organization_user, organization: organization, user: free_user) }

  let(:current_user) { organization_owner.user }
  let(:repository_id) { Gitlab::Utils.uuid_v7 }
  let(:repository) { ArtifactRegistry::Repository.new('id' => repository_id, 'name' => 'maven-releases') }
  let(:presented_repository) { ArtifactRegistry::RepositoryPresenter.new(repository, organization: organization) }
  let(:next_cursor_id) { nil }
  let(:service_response) do
    ServiceResponse.success(payload: { organization_users: [free_organization_user], next_cursor_id: next_cursor_id })
  end

  let(:lookahead) { :not_given }
  let(:args) { { search: 'searchable' } }

  def cursor_for(user_id)
    Base64.urlsafe_encode64("u:#{user_id}")
  end

  before do
    allow(::ArtifactRegistry::AssignableUsersService).to receive(:new)
      .and_return(instance_double(::ArtifactRegistry::AssignableUsersService, execute: service_response))
  end

  subject(:result) do
    resolve(described_class, obj: presented_repository, args: args, lookahead: lookahead,
      ctx: { current_user: current_user },
      field_opts: {
        connection_extension: ::Gitlab::Graphql::Extensions::ForwardOnlyExternallyPaginatedArrayExtension
      })
  end

  it 'requires the search argument' do
    expect(described_class.arguments['search'].type).to be_non_null
  end

  it 'returns the page of the service, with no next page when it gives no cursor', :aggregate_failures do
    expect(result.items).to eq([free_organization_user])
    expect(result.end_cursor).to be_nil
    expect(result.has_next_page).to be(false)
  end

  it 'searches from the first row through the organization the presenter carries, at the page limit' do
    result

    expect(::ArtifactRegistry::AssignableUsersService).to have_received(:new).with(
      current_user: current_user,
      organization: organization,
      repository_id: repository_id,
      search: 'searchable',
      page_size: described_class::MAX_PAGE_SIZE,
      after_user_id: 0
    )
  end

  context 'when the fields of the nodes are selected' do
    let(:lookahead) { positive_lookahead }

    it 'preloads the user of each returned organization user' do
      expect(result.items.first.association(:user)).to be_loaded
    end
  end

  describe 'pagination' do
    context 'when the service gives a cursor' do
      let(:next_cursor_id) { free_organization_user.user_id }

      it 'encodes it as the end cursor of a next page', :aggregate_failures do
        expect(result.end_cursor).to eq(cursor_for(free_organization_user.user_id))
        expect(result.has_next_page).to be(true)
      end
    end

    context 'with `first` and `after`' do
      let(:args) { { search: 'searchable', first: 2, after: cursor_for(42) } }

      it 'passes the page size and the decoded cursor to the service' do
        result

        expect(::ArtifactRegistry::AssignableUsersService).to have_received(:new)
          .with(hash_including(page_size: 2, after_user_id: 42))
      end
    end

    context 'when `first` is above the page limit' do
      let(:args) { { search: 'searchable', first: described_class::MAX_PAGE_SIZE + 1 } }

      it 'clamps the page size to the limit' do
        result

        expect(::ArtifactRegistry::AssignableUsersService).to have_received(:new)
          .with(hash_including(page_size: described_class::MAX_PAGE_SIZE))
      end
    end

    context 'when `first` is not positive' do
      let(:args) { { search: 'searchable', first: 0 } }

      it 'raises before searching' do
        expect_graphql_error_to_be_created(
          Gitlab::Graphql::Errors::ArgumentError, '`first` must be a positive integer.'
        ) { result }
        expect(::ArtifactRegistry::AssignableUsersService).not_to have_received(:new)
      end
    end

    context 'when the cursor is malformed' do
      let(:args) { { search: 'searchable', after: cursor } }

      where(:cursor) do
        [
          'not base64!',
          *%w[abc 2 ou:1 u:-1 u:0 u:010 u:0x10 u:1_0 u:999999999999999999999999999999].map do |id|
            Base64.urlsafe_encode64(id)
          end
        ]
      end

      with_them do
        it 'raises before searching' do
          expect_graphql_error_to_be_created(Gitlab::Graphql::Errors::ArgumentError, 'Invalid cursor.') { result }
          expect(::ArtifactRegistry::AssignableUsersService).not_to have_received(:new)
        end
      end
    end
  end

  it 'checks the rate limit before searching' do
    expect(::Gitlab::ApplicationRateLimiter).to receive(:throttled?)
      .with(:autocomplete_users, scope: { user: current_user }).and_return(true)

    expect_graphql_error_to_be_created(Gitlab::Graphql::Errors::ResourceNotAvailable) { result }
    expect(::ArtifactRegistry::AssignableUsersService).not_to have_received(:new)
  end

  context 'when the user is a member but not an owner' do
    let(:current_user) { free_user }

    it 'returns the page of the service' do
      expect(result.items).to eq([free_organization_user])
    end

    context 'when the organization_members_read_users feature flag is disabled' do
      before do
        stub_feature_flags(organization_members_read_users: false)
      end

      it 'raises with the denied code before searching', :aggregate_failures do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
        expect(result.extensions).to eq(code: 'denied')
        expect(::ArtifactRegistry::AssignableUsersService).not_to have_received(:new)
      end
    end
  end

  context 'when the user cannot read the organization users' do
    let(:current_user) { create(:user) }

    it 'raises with the denied code before searching', :aggregate_failures do
      expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
      expect(result.extensions).to eq(code: 'denied')
      expect(::ArtifactRegistry::AssignableUsersService).not_to have_received(:new)
    end
  end

  context 'when the candidates cannot be looked up' do
    let(:service_response) { ServiceResponse.error(message: 'lookup failed', reason: reason) }

    where(:reason, :code) do
      :permission_denied | 'denied'
      :not_found         | 'denied'
      :signed_out        | 'denied'
      :unavailable       | 'unavailable'
      :timeout           | 'unavailable'
      :unauthenticated   | 'unavailable'
      :search_too_broad  | 'search_too_broad'
      :invalid_request   | 'invalid_request'
      :unknown           | 'unknown'
      :something_else    | 'unknown'
    end

    with_them do
      it 'raises with the mapped code and no list', :aggregate_failures do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
        expect(result.message).to eq('lookup failed')
        expect(result.extensions).to eq(code: code)
      end
    end
  end
end
