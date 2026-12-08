# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::DastSiteTokens::Create, feature_category: :dynamic_application_security_testing do
  include GraphqlHelpers

  let(:group) { create(:group) }
  let(:project) { create(:project, group: group) }
  let(:current_user) { create(:user) }
  let(:full_path) { project.full_path }
  let(:target_url) { generate(:url) }
  let(:dast_site_token) { DastSiteToken.find_by!(project: project, token: uuid) }
  let(:uuid) { '0000-0000-0000-0000' }

  subject(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }

  before do
    stub_licensed_features(security_on_demand_scans: true)
    allow(SecureRandom).to receive(:uuid).and_return(uuid)
  end

  specify { expect(described_class).to require_graphql_authorizations(:create_on_demand_dast_scan) }

  describe '#resolve' do
    subject(:mutation_result) do
      mutation.resolve(
        full_path: full_path,
        target_url: target_url
      )
    end

    context 'when on demand scan feature is enabled' do
      context 'when the project does not exist' do
        let(:full_path) { 'project-does-not-exist' }

        it 'raises an exception' do
          expect { mutation_result }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
        end
      end

      context 'when the user can run a dast scan' do
        before do
          project.add_developer(current_user)
        end

        context 'when target URL is omitted' do
          let(:target_url) { nil }

          it 'returns an error' do
            expect(mutation_result[:errors]).to include('Target URL is required')
          end
        end

        it 'returns the dast_site_token id' do
          expect(mutation_result[:id]).to eq(dast_site_token.to_global_id)
        end

        it 'returns the dast_site_token status' do
          expect(mutation_result[:status]).to eq('pending')
        end

        it 'returns the dast_site_token token' do
          expect(mutation_result[:token]).to eq(SecureRandom.uuid)
        end

        context 'when the associated dast_site_validation has been validated' do
          it 'returns the correct status' do
            create(:dast_site_validation, dast_site_token: mutation_result[:id].find, state: :failed)

            result = mutation.resolve(
              full_path: full_path,
              target_url: target_url
            )

            expect(result[:status]).to eq('failed')
          end
        end
      end
    end
  end
end
