# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Profiles::BillingsController, :saas, feature_category: :subscription_management do
  let_it_be(:user) { create(:user, :with_namespace) }

  describe 'GET /-/profile/billings' do
    before do
      sign_in(user)
      allow_next_instance_of(GitlabSubscriptions::FetchSubscriptionPlansService) do |instance|
        allow(instance).to receive(:execute).and_return([])
      end
    end

    it 'renders index with 200 status code' do
      get profile_billings_path

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to have_css('#js-pricing-information')
    end

    it 'fetch subscription plans data from customers.gitlab.com' do
      group = create(:group_with_plan, plan: :free_plan, owners: user)
      plans_data = [Hashie::Mash.new(code: ::Plan::PREMIUM, id: "premium-plan-id")]
      expect_next_instance_of(GitlabSubscriptions::FetchSubscriptionPlansService) do |instance|
        expect(instance).to receive(:execute).and_return(plans_data)
      end

      get profile_billings_path

      expect(response.body).to have_css('#js-pricing-information')
      expect(response.body).to include(group.name)
    end

    context 'when CustomersDot is unavailable' do
      before do
        allow_next_instance_of(GitlabSubscriptions::FetchSubscriptionPlansService) do |instance|
          allow(instance).to receive(:execute).and_return(nil)
        end
      end

      it 'renders a different partial' do
        get profile_billings_path

        expect(response.body).to include('Subscription service outage')
        expect(response.body).to have_no_css('#js-pricing-information')
      end
    end
  end
end
