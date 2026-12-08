# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Organizations::Menus::ManageMenu, feature_category: :navigation do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:member) { create(:user) }

  let(:user) { owner }
  let(:context) { Sidebars::Context.new(current_user: user, container: organization) }
  let(:menu) { described_class.new(context) }

  subject(:access_item) { menu.renderable_items.find { |item| item.item_id == :organization_access } }

  before_all do
    create(:organization_user, :owner, organization: organization, user: owner)
    create(:organization_user, organization: organization, user: member)
    create(:artifact_registry_namespace_mapping, organization: organization)
  end

  describe 'the Organization access item' do
    it 'links to the organization access page without calling IAM', :aggregate_failures do
      expect(::ArtifactRegistry::AccessManagerCheckService).not_to receive(:new)

      expect(access_item).to be_present
      expect(access_item.link).to eq(Gitlab::Routing.url_helpers.access_organization_path(organization))
    end

    context 'when the `organization_access_ui` feature flag is disabled' do
      before do
        stub_feature_flags(organization_access_ui: false)
      end

      it 'does not show the item' do
        expect(access_item).to be_nil
      end
    end

    context 'when the user is a member without the owner role' do
      let(:user) { member }
      let(:can_manage_artifact_registry_access) { false }
      let(:lookup_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }

      # Stubs only the IAM answer, so the real membership, namespace mapping and role id checks run.
      before do
        allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)
        allow(Authn::TokenExchange::TokenIssuer).to receive(:new)
          .and_return(instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token'))
        allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(lookup_client)

        relationships = Array(can_manage_artifact_registry_access ? :artifact_admin : nil).map do |role|
          ::Gitlab::Iam::Relationships::V1::Relationship.new(
            role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(role))
          )
        end
        allow(lookup_client).to receive(:read)
          .and_return(::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: relationships))
      end

      it 'does not show the item' do
        expect(access_item).to be_nil
      end

      context 'when IAM cannot answer' do
        before do
          allow(lookup_client).to receive(:read).and_raise(
            Authn::IamService::LookupRelationshipsClient::RequestError.new('down', reason: :unavailable)
          )
        end

        it 'does not show the item after asking IAM', :aggregate_failures do
          expect(access_item).to be_nil
          expect(lookup_client).to have_received(:read)
        end
      end

      context 'when the user can manage Artifact Registry access' do
        let(:can_manage_artifact_registry_access) { true }

        it 'shows the item' do
          expect(access_item).to be_present
        end

        context 'when the `organization_access_ui` feature flag is disabled' do
          before do
            stub_feature_flags(organization_access_ui: false)
          end

          it 'does not show the item' do
            expect(access_item).to be_nil
          end
        end
      end
    end
  end
end
