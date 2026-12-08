# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::HomepageData, feature_category: :notifications do
  let(:user) { build(:user) }
  let(:controller_class) do
    Class.new do
      include HomepageData
      include MergeRequestsHelper
      include Rails.application.routes.url_helpers
    end
  end

  let(:controller) { controller_class.new }
  let(:helpers_class) do
    Class.new do
      include ApplicationHelper
      include Users::CalloutsHelper
    end
  end

  let(:show_promo) { true }
  let(:helpers_proxy) do
    instance_double(helpers_class,
      show_use_gitlab_locally_homepage_widget?: true,
      show_rebased_2026_promo?: show_promo)
  end

  subject(:homepage_data) { controller.send(:homepage_app_data, user) }

  before do
    allow(controller).to receive_messages(current_user: user, helpers: helpers_proxy,
      activity_dashboard_path: '/activity')
    allow(user).to receive(:recent_push).and_return(nil)
  end

  context 'when the rebased_2026_promo SaaS feature is available' do
    before do
      stub_saas_features(rebased_2026_promo: true)
    end

    it 'passes the promo visibility to the frontend' do
      expect(homepage_data[:show_rebased_promo]).to eq('true')
    end

    context 'when the promo should not be shown' do
      let(:show_promo) { false }

      it 'passes false to the frontend' do
        expect(homepage_data[:show_rebased_promo]).to eq('false')
      end
    end
  end

  context 'when the rebased_2026_promo SaaS feature is not available' do
    before do
      stub_saas_features(rebased_2026_promo: false)
    end

    it 'does not include the promo visibility' do
      expect(homepage_data).not_to have_key(:show_rebased_promo)
    end
  end
end
