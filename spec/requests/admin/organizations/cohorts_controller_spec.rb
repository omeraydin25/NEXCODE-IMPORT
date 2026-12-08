# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::Organizations::CohortsController, feature_category: :organization do
  let_it_be(:organization) { create(:common_organization) }
  let_it_be(:admin) { create(:admin) }
  let_it_be(:organization_owner) { create(:user, :organization_owner) }

  describe 'GET #index' do
    subject(:request) { get organization_admin_cohorts_path(organization) }

    context 'when user is an organization owner' do
      before do
        sign_in(organization_owner)
      end

      it 'returns not found' do
        request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when user is an instance admin', :enable_admin_mode do
      before do
        sign_in(admin)
      end

      it 'returns not found' do
        request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
