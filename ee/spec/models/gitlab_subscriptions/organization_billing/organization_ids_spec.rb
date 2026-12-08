# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::OrganizationBilling::OrganizationIds, feature_category: :subscription_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:disabled_organization) { create(:organization) }
  let_it_be(:default_organization) do
    create(:organization, :default) # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- the default Organization is excluded
  end

  before do
    stub_feature_flags(organization_billing: organization)
  end

  describe '.filter' do
    it 'returns the Organizations with organization_billing on, without the default Organization' do
      ids = described_class.filter(
        [default_organization.id, organization.id, disabled_organization.id, nil, organization.id]
      )

      expect(ids).to eq([organization.id])
    end

    it 'does not query when only the default Organization is given' do
      expect do
        expect(described_class.filter([default_organization.id])).to eq([])
      end.not_to exceed_query_limit(0)
    end

    it 'excludes the default Organization and a disabled Organization from an id subquery' do
      groups = [organization, disabled_organization, default_organization].map do |group_organization|
        create(:group, organization: group_organization)
      end

      organization_ids = ::Namespace.id_in(groups).select(:organization_id)

      expect(described_class.filter(organization_ids)).to eq([organization.id])
    end

    it 'does not query while organization_billing is off for everyone' do
      allow(described_class).to receive(:possibly_enabled?).and_return(false)
      organization_ids = ::Namespace.select(:organization_id)

      expect { expect(described_class.filter(organization_ids)).to eq([]) }.not_to exceed_query_limit(0)
    end
  end

  describe '.linked', :saas do
    it 'returns the linked Organizations with organization_billing on' do
      [organization, disabled_organization].each do |linked_organization|
        subscription = create(:gitlab_subscription, namespace: create(:group, organization: linked_organization))
        create(:organization_gitlab_subscription, organization: linked_organization, gitlab_subscription: subscription)
      end
      create(:group, organization: create(:organization))

      expect(described_class.linked).to eq([organization.id])
    end

    it 'does not query while organization_billing is off for everyone' do
      allow(described_class).to receive(:possibly_enabled?).and_return(false)

      expect { expect(described_class.linked).to eq([]) }.not_to exceed_query_limit(0)
    end
  end

  describe '.possibly_enabled?' do
    it 'is true when organization_billing is on for an Organization' do
      expect(described_class.possibly_enabled?).to be(true)
    end

    it 'is false when organization_billing is off and has never been set' do
      allow(Feature).to receive(:enabled?).and_call_original
      allow(Feature).to receive(:enabled?).with(:organization_billing, :instance).and_return(false)
      allow(Feature).to receive(:persisted_name?).and_call_original
      allow(Feature).to receive(:persisted_name?).with(:organization_billing).and_return(false)

      expect(described_class.possibly_enabled?).to be(false)
    end
  end
end
