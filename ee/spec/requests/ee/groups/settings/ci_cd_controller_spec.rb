# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Settings::CiCdController, feature_category: :continuous_integration do
  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user) }

  before do
    stub_licensed_features(protected_environments: true)
    sign_in(user)
  end

  context 'as an owner' do
    before_all do
      group.add_owner(user)
    end

    describe 'GET /groups/:group_id/-/settings/ci_cd' do
      let!(:group_protected_environment) { create(:protected_environment, :production, :group_level, group: group) }

      it 'renders the group protected environments settings', :aggregate_failures do
        get group_settings_ci_cd_path(group)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_css("#js-protected-environments[data-entity-id='#{group.id}']" \
          "[data-entity-type='groups']")
      end

      it 'excludes the deployment tier from dropdown if a corresponding environment is protected',
        :aggregate_failures do
        get group_settings_ci_cd_path(group)

        expect(response).to have_gitlab_http_status(:ok)

        tiers = Capybara.string(response.body).find_by_id('js-protected-environments')[:'data-tiers']

        expect(Gitlab::Json.safe_parse(tiers)).to match_array(%w[staging testing development other])
      end
    end
  end
end
