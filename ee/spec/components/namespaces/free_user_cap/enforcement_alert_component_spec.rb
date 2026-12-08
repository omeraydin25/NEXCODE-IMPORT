# frozen_string_literal: true

require "spec_helper"

RSpec.describe Namespaces::FreeUserCap::EnforcementAlertComponent, :with_trial_types, :saas, :aggregate_failures, feature_category: :seat_cost_management do
  let_it_be_with_reload(:namespace) { create(:group) }
  let_it_be_with_refind(:user) { create(:user) }
  let(:content_class) { '_content_class_' }
  let(:free_user_cap_over_limit?) { true }
  let(:title) do
    "Your top-level group #{namespace.name} is over the #{::Namespaces::FreeUserCap.dashboard_limit} " \
      "user limit and has been placed in a read-only state."
  end

  subject(:component) do
    described_class.new(namespace: namespace, user: user, content_class: content_class)
  end

  before do
    allow_next_instance_of(::Namespaces::FreeUserCap::Enforcement) do |free_user_cap|
      allow(free_user_cap).to receive(:over_limit?).and_return(free_user_cap_over_limit?)
    end
  end

  context 'when user is authorized to see alert' do
    before_all do
      namespace.add_owner(user)
    end

    context 'when over the limit' do
      it 'has content for the alert' do
        render_inline(component)

        expect(page).to have_text(title)
        expect(page).to have_css('.gl-alert-actions')
        expect(page).to have_link('read-only', href: help_page_path('user/free_user_limit.md'))
        expect(page).to have_link('Manage members', href: group_usage_quotas_path(namespace))

        expect(page).to have_link(
          'Explore paid plans',
          href: group_billings_path(namespace, source: 'user-limit-alert-enforcement')
        )

        expect(page).to have_css(".#{content_class}")

        expect(page).to have_css('[data-testid="user-over-limit-free-plan-alert"]')
      end

      it 'renders all the expected tracking items' do
        render_inline(component)

        property = 'enforcement_user_limit_banner'

        expect(page).to have_tracking(action: 'render', label: 'user_limit_banner', property: property)
        expect(page).to have_tracking(action: 'click_button', label: 'manage_members', property: property)
        expect(page).to have_tracking(action: 'click_button', label: 'explore_paid_plans', property: property)
        expect(page).to have_tracking(action: 'click_link', label: 'free_user_limit', property: property)
      end
    end

    context 'when limit has not been reached' do
      let(:free_user_cap_over_limit?) { false }

      it 'does not render the alert' do
        render_inline(component)

        expect(page).to have_no_text(title)
      end
    end
  end

  context 'when user is not authorized to see alert' do
    before_all do
      namespace.add_guest(user)
    end

    it 'does not render the alert' do
      render_inline(component)

      expect(page).to have_no_text(title)
    end
  end

  context 'when user does not exist' do
    let_it_be(:user) { nil }

    it 'does not render the alert' do
      render_inline(component)

      expect(page).to have_no_text(title)
    end
  end
end
