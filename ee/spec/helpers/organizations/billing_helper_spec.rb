# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::BillingHelper, :saas, feature_category: :subscription_management do
  using RSpec::Parameterized::TableSyntax

  let(:organization) { build_stubbed(:organization) }
  let(:end_date) { Date.current + 1.year }
  let(:subscription) { build_stubbed(:gitlab_subscription, plan_code: Plan::ULTIMATE, end_date: end_date) }
  let(:plan) { GitlabSubscriptions::SystemDefined::Plan.find_by(name: Plan::ULTIMATE) }
  let(:nominated_group) do
    build_stubbed(:group, name: 'Acme Engineering', path: 'acme-engineering')
  end

  let(:plans_data) do
    [Hashie::Mash.new(id: 'premium-id', code: Plan::PREMIUM), Hashie::Mash.new(id: 'ultimate-id', code: Plan::ULTIMATE)]
  end

  before do
    allow(nominated_group).to receive_messages(actual_plan: plan, eligible_for_trial?: true, trial_active?: false)
    allow(organization).to receive_messages(gitlab_subscription: subscription, billing_namespace: nominated_group)
  end

  describe '#organization_billing_data' do
    subject(:view_model) { Gitlab::Json::SafeParser.parse(helper.organization_billing_data(organization)[:view_model]) }

    it 'returns the organization global id' do
      expect(helper.organization_billing_data(organization)[:organization_gid])
        .to eq(organization.to_global_id.to_s)
    end

    it 'returns the plan and the expiry details', :aggregate_failures do
      expect(view_model['gitlab_subscription']).to eq(
        'plan' => { 'name' => 'ultimate', 'title' => 'Ultimate' },
        'expired' => false,
        'end_date' => end_date.iso8601,
        'renew_url' => Gitlab::Routing.url_helpers.subscription_portal_renew_subscription_url(nominated_group.id)
      )
    end

    context 'when the subscription has expired' do
      let(:end_date) { Date.current - 1.day }

      it 'returns the expired flag and the end date', :aggregate_failures do
        expect(view_model.dig('gitlab_subscription', 'expired')).to be(true)
        expect(view_model.dig('gitlab_subscription', 'end_date')).to eq(end_date.iso8601)
      end
    end

    context 'when a free subscription has a past end date' do
      let(:subscription) { build_stubbed(:gitlab_subscription, :free, end_date: Date.current - 1.day) }

      it 'does not return it as expired' do
        expect(view_model.dig('gitlab_subscription', 'expired')).to be(false)
      end
    end

    context 'when the subscription has no end date' do
      let(:end_date) { nil }

      it 'returns it as not expired', :aggregate_failures do
        expect(view_model.dig('gitlab_subscription', 'expired')).to be(false)
        expect(view_model.dig('gitlab_subscription', 'end_date')).to be_nil
      end
    end

    context 'when the nominated group resolves to the free plan' do
      let(:plan) { GitlabSubscriptions::SystemDefined::Plan.free }

      it 'returns the free plan name and title' do
        expect(view_model.dig('gitlab_subscription', 'plan')).to eq('name' => 'free', 'title' => 'Free')
      end
    end

    context 'when the organization has no subscription' do
      let(:subscription) { nil }

      it { is_expected.to eq('gitlab_subscription' => nil, 'upgrade_plans' => nil) }
    end

    context 'without plans data' do
      it 'returns no upgrade plans' do
        expect(view_model['upgrade_plans']).to be_nil
      end
    end
  end

  describe '#organization_billing_data with plans data' do
    subject(:upgrade_plans) do
      Gitlab::Json::SafeParser.parse(helper.organization_billing_data(organization, plans_data)[:view_model])
        .fetch('upgrade_plans')
    end

    it 'returns the upgrade and trial values for the nominated group', :aggregate_failures do
      expect(upgrade_plans).to eq(
        'upgrade_to_premium_url' => helper.plan_purchase_url(nominated_group, plans_data[0]),
        'upgrade_to_ultimate_url' => helper.plan_purchase_url(nominated_group, plans_data[1]),
        'upgrade_to_premium_tracking_url' => helper.track_cart_abandonment_gitlab_subscriptions_hand_raise_leads_path(
          namespace_id: nominated_group.id, plan: Plan::PREMIUM),
        'upgrade_to_ultimate_tracking_url' => helper.track_cart_abandonment_gitlab_subscriptions_hand_raise_leads_path(
          namespace_id: nominated_group.id, plan: Plan::ULTIMATE),
        'eligible_for_trial' => true,
        'trial_active' => false,
        'start_trial_path' => helper.new_trial_path(namespace_id: nominated_group.id)
      )
    end

    context 'when the nominated group can upgrade its paid subscription' do
      before do
        allow(nominated_group).to receive(:upgradable?).and_return(true)
      end

      it 'returns the upgrade urls' do
        expect(upgrade_plans).to include(
          'upgrade_to_premium_url' => Gitlab::Routing.url_helpers
            .subscription_portal_upgrade_subscription_url(nominated_group.id, 'premium-id'),
          'upgrade_to_ultimate_url' => Gitlab::Routing.url_helpers
            .subscription_portal_upgrade_subscription_url(nominated_group.id, 'ultimate-id')
        )
      end
    end

    context 'when the plans data has no Premium or Ultimate plan' do
      let(:plans_data) { [Hashie::Mash.new(id: 'free-id', code: Plan::FREE)] }

      it { is_expected.to be_nil }
    end

    context 'when the plans data is nil' do
      let(:plans_data) { nil }

      it { is_expected.to be_nil }
    end
  end

  describe '#show_organization_billing_sales_block?' do
    where(:plan_name, :expired, :expected) do
      Plan::FREE | false | true
      Plan::PREMIUM | false | true
      Plan::ULTIMATE | false | false
      Plan::GOLD | false | false
      Plan::OPEN_SOURCE | false | false
      Plan::PREMIUM | true | false
    end

    with_them do
      let(:plan) { GitlabSubscriptions::SystemDefined::Plan.find_by(name: plan_name) }
      let(:end_date) { expired ? Date.current - 1.day : Date.current + 1.year }

      it { expect(helper.show_organization_billing_sales_block?(organization)).to eq(expected) }
    end

    context 'when a free subscription has a past end date' do
      let(:plan) { GitlabSubscriptions::SystemDefined::Plan.free }
      let(:subscription) { build_stubbed(:gitlab_subscription, :free, end_date: Date.current - 1.day) }

      it { expect(helper.show_organization_billing_sales_block?(organization)).to be(true) }
    end

    context 'without a billing namespace' do
      before do
        allow(organization).to receive_messages(gitlab_subscription: nil, billing_namespace: nil)
      end

      it { expect(helper.show_organization_billing_sales_block?(organization)).to be(false) }
    end
  end
end
