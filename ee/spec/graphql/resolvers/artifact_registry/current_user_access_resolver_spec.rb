# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::ArtifactRegistry::CurrentUserAccessResolver, feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:current_user) { create(:user, organization: organization) }

  let(:repository) { ArtifactRegistry::Repository.new('id' => Gitlab::Utils.uuid_v7, 'name' => 'maven-releases') }
  let(:presented_repository) { ArtifactRegistry::RepositoryPresenter.new(repository, organization: organization) }
  let(:access) { { retains_access: true, remains_admin: false, can_read_inherited_roles: false } }

  let(:service_response) { ServiceResponse.success(payload: access) }

  subject(:result) { resolve(described_class, obj: presented_repository, ctx: { current_user: current_user }) }

  before do
    allow(::ArtifactRegistry::CurrentUserAccessService).to receive(:new)
      .and_return(instance_double(::ArtifactRegistry::CurrentUserAccessService, execute: service_response))
  end

  it "returns the service's answer, read through the organization the presenter carries", :aggregate_failures do
    expect(result).to eq(access)
    expect(::ArtifactRegistry::CurrentUserAccessService).to have_received(:new)
      .with(current_user: current_user, organization: organization)
  end

  context 'when the access cannot be read' do
    let(:service_response) { ServiceResponse.error(message: 'lookup failed', reason: reason) }

    where(:reason, :code) do
      :permission_denied | 'denied'
      :not_found         | 'denied'
      :signed_out        | 'denied'
      :unavailable       | 'unavailable'
      :timeout           | 'unavailable'
      :unauthenticated   | 'unavailable'
      :invalid_request   | 'invalid_request'
      :something_else    | 'unknown'
      nil                | 'unknown'
    end

    with_them do
      it 'raises with the mapped code and no value', :aggregate_failures do
        expect(result).to be_a(Gitlab::Graphql::Errors::ResourceNotAvailable)
        expect(result.message).to eq('lookup failed')
        expect(result.extensions).to eq(code: code)
      end
    end
  end
end
