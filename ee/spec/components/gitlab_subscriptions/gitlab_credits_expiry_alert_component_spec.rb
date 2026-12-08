# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable RSpec/FactoryBot/AvoidCreate -- the component queries add-on purchases and group callouts
RSpec.describe GitlabSubscriptions::GitlabCreditsExpiryAlertComponent, :saas, feature_category: :purchase do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, owners: user) }
  let_it_be_with_reload(:add_on_purchase) do
    create(:gitlab_subscription_add_on_purchase, :gitlab_credits, namespace: group, purchase_xid: 'A-S00000001')
  end

  let(:expires_on) { Date.new(2027, 3, 13) }
  let(:today) { expires_on - 10.days }
  let(:current_user) { User.find(user.id) } # fresh object, User memoizes its callouts
  let(:renew_url) { ::Gitlab::Routing.url_helpers.subscription_portal_renew_subscription_by_name_url('A-S00000001') }

  subject(:component) do
    travel_to(today) { render_inline(described_class.new(user: current_user, group: group)) }
  end

  before do
    add_on_purchase.update!(expires_on: expires_on)
  end

  context 'when the subscription expires within 30 days', :aggregate_failures do
    it 'renders the expiring alert with a renew button' do
      expect(component).to have_text('Your GitLab Credits subscription expires on March 13, 2027')
      expect(component).to have_text("Renew to keep your group's monthly commitment pool after this date.")
      expect(component).to have_link('Renew subscription', href: renew_url)
      expect(component).to have_dismissible_callout(feature_id: 'gitlab_credits_expiring_alert', group: group)
    end

    context 'when the user dismissed it during this term' do
      before do
        create(:group_callout, user: user, group: group, feature_name: 'gitlab_credits_expiring_alert',
          dismissed_at: today - 1.day)
      end

      it { is_expected.to have_no_text('Your GitLab Credits subscription') }
    end

    context 'when the user dismissed it before the alert started' do
      before do
        create(:group_callout, user: user, group: group, feature_name: 'gitlab_credits_expiring_alert',
          dismissed_at: expires_on - 1.year)
      end

      it { is_expected.to have_text('Your GitLab Credits subscription expires on March 13, 2027') }
    end
  end

  context 'when the subscription expires in more than 30 days' do
    let(:today) { expires_on - 31.days }

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when the subscription has expired', :aggregate_failures do
    let(:today) { expires_on }

    it 'renders the expired alert with a renew button' do
      expect(component).to have_text('Your GitLab Credits subscription has expired')
      expect(component).to have_text('Your group no longer has a monthly commitment pool. Renew to restore it.')
      expect(component).to have_link('Renew subscription', href: renew_url)
      expect(component).to have_dismissible_callout(feature_id: 'gitlab_credits_expired_alert', group: group)
    end

    context 'when the user dismissed the expiring alert' do
      before do
        create(:group_callout, user: user, group: group, feature_name: 'gitlab_credits_expiring_alert',
          dismissed_at: today - 1.day)
      end

      it { is_expected.to have_text('Your GitLab Credits subscription has expired') }
    end
  end

  context 'when the group has a paid plan' do
    before do
      allow(group).to receive(:paid?).and_return(true)
    end

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when the group has no GitLab Credits purchase' do
    before do
      duo_pro = GitlabSubscriptions::SystemDefined::AddOn.find_by!(name: 'code_suggestions')
      add_on_purchase.update!(subscription_add_on_uid: duo_pro.id)
    end

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when the GitLab Credits purchase is a trial' do
    before do
      add_on_purchase.update!(trial: true)
    end

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when the user cannot manage billing' do
    let(:current_user) { create(:user, maintainer_of: group) }

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when the user is absent' do
    let(:current_user) { nil }

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when not on GitLab.com' do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end

  context 'when the group is a subgroup' do
    let_it_be(:subgroup) { create(:group, parent: group) }

    subject(:component) do
      travel_to(today) { render_inline(described_class.new(user: current_user, group: subgroup)) }
    end

    it { is_expected.to have_no_text('Your GitLab Credits subscription') }
  end
end
# rubocop:enable RSpec/FactoryBot/AvoidCreate
