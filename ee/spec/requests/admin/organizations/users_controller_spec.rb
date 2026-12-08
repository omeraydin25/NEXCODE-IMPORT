# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::Organizations::UsersController, feature_category: :organization do
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:organization_owner) { create(:user, :organization_owner) }

  describe 'GET #index' do
    before do
      stub_saas_features(organization_admin_cohorts: true)
      sign_in(organization_owner)
    end

    it 'renders the Cohorts tab scoped to the organization' do
      get organization_admin_users_path(organization)

      expect(response.body).to include(organization_admin_cohorts_path(organization))
    end

    it 'redirects the cohorts tab parameter to the organization cohorts page' do
      get organization_admin_users_path(organization, tab: 'cohorts')

      expect(response).to redirect_to(organization_admin_cohorts_path(organization))
    end
  end
end
