# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::TokenExchange::OrganizationResolver, feature_category: :system_access do
  let_it_be(:user) { create(:user) }

  let(:audience) { 'gitlab-artifact-registry' }
  let(:resource_organization) { nil }
  let(:organization_id) { nil }

  subject(:resolved) do
    described_class.new(
      user, audience: audience, resource_organization: resource_organization, organization_id: organization_id
    ).execute
  end

  context 'when the caller belongs to no Artifact Registry organization' do
    it 'falls back to the organization that owns the account' do
      expect(resolved).to eq(user.organization)
    end

    it 'falls back even when they belong to organizations without Artifact Registry' do
      create(:organization_user, organization: create(:organization), user: user)

      expect(resolved).to eq(user.organization)
    end
  end

  context 'when the caller belongs to exactly one Artifact Registry organization' do
    let_it_be(:organization) { create(:organization) }

    before_all do
      create(:artifact_registry_namespace_mapping, organization: organization)
      create(:organization_user, organization: organization, user: user)
    end

    it 'resolves to that organization, not the one owning the account', :aggregate_failures do
      expect(resolved).to eq(organization)
      expect(resolved).not_to eq(user.organization)
    end

    it 'ignores an Artifact Registry organization the caller does not belong to' do
      create(:artifact_registry_namespace_mapping, organization: create(:organization))

      expect(resolved).to eq(organization)
    end
  end

  context 'when the caller belongs to more than one Artifact Registry organization' do
    before do
      2.times do
        organization = create(:organization)
        create(:artifact_registry_namespace_mapping, organization: organization)
        create(:organization_user, organization: organization, user: user)
      end
    end

    # Refused rather than guessed: a token naming the wrong organization
    # resolves to a different principal in IAM and sees none of the caller's
    # roles.
    it 'refuses rather than picking one' do
      expect { resolved }.to raise_error(described_class::AmbiguousOrganizationError, /Pass organization_id/)
    end
  end

  context 'when organization_id is given' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:other_organization) { create(:organization) }

    before_all do
      [organization, other_organization].each do |org|
        create(:artifact_registry_namespace_mapping, organization: org)
        create(:organization_user, organization: org, user: user)
      end
    end

    context 'when it names one of the caller\'s Artifact Registry organizations' do
      let(:organization_id) { other_organization.id }

      it 'resolves to it, even though the caller belongs to more than one' do
        expect(resolved).to eq(other_organization)
      end
    end

    context 'when the caller is not a member of it' do
      let(:organization_id) do
        create(:organization).tap { |org| create(:artifact_registry_namespace_mapping, organization: org) }.id
      end

      it 'refuses' do
        expect { resolved }.to raise_error(described_class::OrganizationNotFoundError)
      end
    end

    context 'when it names an organization without Artifact Registry' do
      let(:organization_id) { user.organization.id }

      it 'refuses rather than falling back' do
        expect { resolved }.to raise_error(described_class::OrganizationNotFoundError)
      end
    end

    context 'when the organization does not exist' do
      let(:organization_id) { non_existing_record_id }

      it 'refuses' do
        expect { resolved }.to raise_error(described_class::OrganizationNotFoundError)
      end
    end

    context 'when the token is for a resource in another organization' do
      let(:resource_organization) { create(:organization) }
      let(:organization_id) { organization.id }

      it 'refuses rather than using either one' do
        expect { resolved }.to raise_error(described_class::OrganizationNotFoundError)
      end
    end

    context 'when it names the resource organization' do
      let(:resource_organization) { organization }
      let(:organization_id) { organization.id }

      it 'resolves to it' do
        expect(resolved).to eq(organization)
      end
    end

    context 'when the audience does not infer from Artifact Registry memberships' do
      let(:audience) { 'gitlab-autoflow' }

      context 'when it names the organization that owns the account' do
        let(:organization_id) { user.organization.id }

        it 'resolves to it' do
          expect(resolved).to eq(user.organization)
        end
      end

      context 'when it names an Artifact Registry organization the caller belongs to' do
        let(:organization_id) { organization.id }

        it 'refuses rather than using it' do
          expect { resolved }.to raise_error(described_class::OrganizationNotFoundError)
        end
      end
    end
  end

  context 'when the audience does not infer from Artifact Registry memberships' do
    let(:audience) { 'gitlab-autoflow' }

    before do
      2.times do
        organization = create(:organization)
        create(:artifact_registry_namespace_mapping, organization: organization)
        create(:organization_user, organization: organization, user: user)
      end
    end

    it 'takes the organization that owns the account, even with several memberships' do
      expect(resolved).to eq(user.organization)
    end
  end

  context 'when the token is for a resource with an organization' do
    let(:resource_organization) { create(:organization) }

    it 'takes the resource organization over the account and the memberships', :aggregate_failures do
      organization = create(:organization)
      create(:artifact_registry_namespace_mapping, organization: organization)
      create(:organization_user, organization: organization, user: user)

      expect(resolved).to eq(resource_organization)
      other = described_class.new(user, audience: 'gitlab-autoflow', resource_organization: resource_organization)

      expect(other.execute).to eq(resource_organization)
    end
  end
end
