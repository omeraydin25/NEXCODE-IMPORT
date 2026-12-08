# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::Organization, feature_category: :organization do
  include GraphqlHelpers

  it 'has the organization analytics permissions' do
    expected_permissions = %i[
      read_ci_cd_analytics
      read_cycle_analytics
      read_dora4_analytics
      read_pro_ai_analytics
    ]

    expected_permissions.each do |permission|
      expect(described_class).to have_graphql_field(permission)
    end
  end

  describe 'organization analytics permissions' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:owner) { create(:organization_owner, organization: organization).user }
    let_it_be(:member) { create(:organization_user, organization: organization).user }

    before do
      stub_licensed_features(ai_analytics: true)
    end

    it 'grants an organization owner the ability' do
      expect(resolve_field(:read_pro_ai_analytics, organization, current_user: owner)).to be(true)
    end

    it 'withholds the ability from a regular organization member' do
      expect(resolve_field(:read_pro_ai_analytics, organization, current_user: member)).to be(false)
    end

    it 'withholds the ability when the feature is not licensed' do
      stub_licensed_features(ai_analytics: false)

      expect(resolve_field(:read_pro_ai_analytics, organization, current_user: owner)).to be(false)
    end

    it 'withholds the ability from an organization owner on GitLab.com' do
      allow(::Gitlab).to receive(:com?).and_return(true)

      expect(resolve_field(:read_pro_ai_analytics, organization, current_user: owner)).to be(false)
    end
  end
end
