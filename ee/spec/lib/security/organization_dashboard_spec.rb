# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::OrganizationDashboard, feature_category: :vulnerability_management do
  describe '.available?' do
    let_it_be_with_reload(:organization) { create(:organization) }

    subject { described_class.available?(organization) }

    it { is_expected.to be(true) }

    context 'when the organization_security_dashboard feature flag is disabled' do
      before do
        stub_feature_flags(organization_security_dashboard: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when the organization is linked to a group' do
      before do
        create(:organization_linked_group, organization: organization)
      end

      it { is_expected.to be(false) }
    end
  end
end
