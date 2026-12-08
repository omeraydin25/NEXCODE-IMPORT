# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::BillingController, :saas, feature_category: :subscription_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:owner) { create(:user, owner_of: organization) }
  let_it_be(:member) { create(:user, organization: organization) }
  let_it_be(:nominated_group_owner) { create(:user) }
  let_it_be(:organization_gitlab_subscription) do
    create(:organization_gitlab_subscription, organization: organization,
      gitlab_subscription: create(:gitlab_subscription, :ultimate,
        namespace: create(:group, organization: organization)))
  end

  let_it_be(:nominated_group) { organization.billing_namespace }

  let(:billing_path) { billing_organization_path(organization) }
  let(:plans_data) do
    [Hashie::Mash.new(id: 'premium-id', code: Plan::PREMIUM), Hashie::Mash.new(id: 'ultimate-id', code: Plan::ULTIMATE)]
  end

  subject(:gitlab_request) { get billing_path }

  before do
    stub_ee_application_setting(should_check_namespace_plan: true)
    allow(GitlabSubscriptions::FetchSubscriptionPlansService)
      .to receive(:new).and_return(instance_double(GitlabSubscriptions::FetchSubscriptionPlansService,
        execute: plans_data))
  end

  def expect_plans_fetch_for(group, plan:)
    expect(GitlabSubscriptions::FetchSubscriptionPlansService)
      .to receive(:new).with(plan: plan, namespace_id: group.id)
      .and_return(instance_double(GitlabSubscriptions::FetchSubscriptionPlansService, execute: plans_data))
  end

  def mount_element
    Nokogiri::HTML.parse(response.body).at_css('#js-organization-billing')
  end

  def mount_modal_element
    Nokogiri::HTML.parse(response.body).at_css('.js-hand-raise-lead-modal')
  end

  def view_model
    Gitlab::Json::SafeParser.parse(mount_element['data-view-model'])
  end

  shared_examples 'a hidden billing page' do
    it 'returns not found and does not render the mount', :aggregate_failures do
      gitlab_request

      expect(response).to have_gitlab_http_status(:not_found)
      expect(mount_element).to be_nil
    end
  end

  describe 'GET #show' do
    context 'when the user is an organization owner' do
      before do
        sign_in(owner)
      end

      it 'renders the mount with the plan and the expiry details', :aggregate_failures do
        gitlab_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(mount_element['data-organization-gid']).to eq(organization.to_global_id.to_s)
        expect(view_model['gitlab_subscription']).to eq(
          'plan' => {
            'name' => nominated_group.gitlab_subscription.plan_name,
            'title' => nominated_group.gitlab_subscription.plan_title
          },
          'expired' => false,
          'end_date' => nominated_group.gitlab_subscription.end_date&.iso8601,
          'renew_url' => Gitlab::Routing.url_helpers.subscription_portal_renew_subscription_url(nominated_group.id)
        )
      end

      it 'renders no upgrade plans or sales block, and does not fetch plans', :aggregate_failures do
        expect(GitlabSubscriptions::FetchSubscriptionPlansService).not_to receive(:new)

        gitlab_request

        expect(view_model['upgrade_plans']).to be_nil
        expect(response.body).not_to include('js-hand-raise-lead-trigger')
        expect(mount_modal_element).to be_nil
      end

      context 'when the subscription has expired' do
        let_it_be(:expired_organization) { create(:organization, owners: owner) }
        let_it_be(:expired_organization_gitlab_subscription) do
          create(:organization_gitlab_subscription, organization: expired_organization,
            gitlab_subscription: create(:gitlab_subscription, :premium, end_date: Date.current - 1.day,
              namespace: create(:group, organization: expired_organization)))
        end

        let(:billing_path) { billing_organization_path(expired_organization) }

        it 'renders the expiry details and no sales block', :aggregate_failures do
          gitlab_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(view_model.dig('gitlab_subscription', 'expired')).to be(true)
          expect(response.body).not_to include('js-hand-raise-lead-trigger')
          expect(mount_modal_element).to be_nil
        end
      end

      context 'when the nominated group is on a trial plan' do
        where(:trait) { %i[premium_trial ultimate_trial ultimate_trial_paid_customer] }

        with_them do
          let_it_be(:trial_organization) { create(:organization, owners: owner) }
          let(:billing_path) { billing_organization_path(trial_organization) }

          before do
            create(:organization_gitlab_subscription, organization: trial_organization,
              gitlab_subscription: create(:gitlab_subscription, trait,
                namespace: create(:group, organization: trial_organization)))
          end

          it_behaves_like 'a hidden billing page'
        end
      end

      context 'when the nominated group is on an active Premium plan' do
        let_it_be(:premium_organization) { create(:organization, owners: owner) }
        let_it_be(:premium_organization_gitlab_subscription) do
          create(:organization_gitlab_subscription, organization: premium_organization,
            gitlab_subscription: create(:gitlab_subscription, :premium,
              namespace: create(:group, organization: premium_organization)))
        end

        let(:billing_path) { billing_organization_path(premium_organization) }

        it 'renders the upgrade plans and the sales block', :aggregate_failures do
          expect_plans_fetch_for(premium_organization.billing_namespace, plan: Plan::PREMIUM)

          gitlab_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(view_model['upgrade_plans']).to include('upgrade_to_ultimate_url')
          expect(response.body).to include('js-organization-billing-sales-block')
        end
      end

      context 'when the nominated group is on the free plan' do
        let_it_be(:free_organization) { create(:organization, owners: owner) }
        let_it_be(:free_organization_gitlab_subscription) do
          create(:organization_gitlab_subscription, organization: free_organization,
            gitlab_subscription: create(:gitlab_subscription, :free,
              namespace: create(:group, organization: free_organization)))
        end

        let(:billing_path) { billing_organization_path(free_organization) }

        it 'renders the free plan, the upgrade plans and the sales block', :aggregate_failures do
          expect_plans_fetch_for(free_organization.billing_namespace, plan: Plan::FREE)

          gitlab_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(view_model.dig('gitlab_subscription', 'plan')).to eq('name' => 'free', 'title' => 'Free')
          expect(view_model['upgrade_plans']).to include('upgrade_to_premium_url', 'start_trial_path')
          expect(response.body).to include('js-hand-raise-lead-trigger')
          expect(response.body).to include('js-organization-billing-sales-block')
          expect(mount_modal_element).to be_present
        end

        context 'when the plans cannot be fetched' do
          let(:plans_data) { nil }

          it 'renders the page without upgrade plans', :aggregate_failures do
            expect_plans_fetch_for(free_organization.billing_namespace, plan: Plan::FREE)

            gitlab_request

            expect(response).to have_gitlab_http_status(:ok)
            expect(view_model['upgrade_plans']).to be_nil
          end
        end
      end

      it_behaves_like 'organization - action disabled by org_pages release flag'

      context 'when the interim_org_billing_ui feature flag is disabled' do
        before do
          stub_feature_flags(interim_org_billing_ui: false)
        end

        it_behaves_like 'a hidden billing page'
      end

      context 'when the organization_billing feature flag is disabled' do
        before do
          stub_feature_flags(organization_billing: false)
        end

        it_behaves_like 'a hidden billing page'
      end

      context 'when the organization has no billing namespace' do
        let_it_be(:unbilled_organization) { create(:organization, owners: owner) }

        let(:billing_path) { billing_organization_path(unbilled_organization) }

        it_behaves_like 'a hidden billing page'
      end
    end

    context 'when the user is an organization member who is not an owner' do
      before do
        sign_in(member)
      end

      it_behaves_like 'a hidden billing page'
    end

    context 'when the user owns the nominated group but not the organization' do
      before_all do
        nominated_group.add_owner(nominated_group_owner)
      end

      before do
        sign_in(nominated_group_owner)
      end

      it_behaves_like 'a hidden billing page'
    end

    context 'when the user is not signed in' do
      it 'redirects to the sign in page' do
        gitlab_request

        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end
end
