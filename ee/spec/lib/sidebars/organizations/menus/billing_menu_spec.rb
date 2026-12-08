# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Organizations::Menus::BillingMenu, :saas, feature_category: :subscription_management do
  # rubocop:disable RSpec/FactoryBot/AvoidCreate -- the edit_billing policy checks organization ownership and the nominated subscription, which requires persisted records
  let_it_be(:organization) { create(:organization) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:member) { create(:user) }

  let(:user) { owner }
  let(:subscription_trait) { :ultimate }
  # A fresh instance, because `billing_namespace` is memoized on the shared organization.
  let(:context) { Sidebars::Context.new(current_user: user, container: Organizations::Organization.find(organization.id)) }

  subject(:menu) { described_class.new(context) }

  before_all do
    create(:organization_user, :owner, organization: organization, user: owner)
    create(:organization_user, organization: organization, user: member)
  end

  before do
    stub_ee_application_setting(should_check_namespace_plan: true)
    create(:organization_gitlab_subscription, organization: organization,
      gitlab_subscription: create(:gitlab_subscription, subscription_trait,
        namespace: create(:group, organization: organization)))
  end

  it 'renders a top-level link to the organization billing page', :aggregate_failures do
    expect(menu.render?).to be(true)
    expect(menu.pick_into_super_sidebar?).to be(true)
    expect(menu.title).to eq('Billing')
    expect(menu.link).to eq(Gitlab::Routing.url_helpers.billing_organization_path(organization))
    expect(menu.renderable_items).to be_empty
  end

  context 'when the `interim_org_billing_ui` feature flag is disabled' do
    before do
      stub_feature_flags(interim_org_billing_ui: false)
    end

    it { expect(menu.render?).to be(false) }
  end

  context 'when the user is a member without the owner role' do
    let(:user) { member }

    it { expect(menu.render?).to be(false) }
  end

  context 'when the nominated group is on a trial plan' do
    let(:subscription_trait) { :premium_trial }

    it { expect(menu.render?).to be(false) }
  end

  context 'when the organization is not nominated' do
    before do
      stub_feature_flags(organization_billing: false)
    end

    it { expect(menu.render?).to be(false) }
  end
  # rubocop:enable RSpec/FactoryBot/AvoidCreate
end
