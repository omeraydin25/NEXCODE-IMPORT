# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::FeatureLibraryController, feature_category: :onboarding do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, developers: user) }

  describe 'GET /-/onboarding/feature_library/catalog' do
    let_it_be(:owner) { create(:user) }
    let_it_be(:owned_group) { create(:group, owners: owner, developers: user) }
    let_it_be(:project) { create(:project, group: owned_group) }

    let(:params) { { panel: 'project', resource_id: project.id } }
    let(:current_user) { owner }

    subject(:request) { get onboarding_feature_library_catalog_path, params: params }

    before do
      stub_feature_flags(feature_catalog_registration_features_page: false)
      sign_in(current_user)
    end

    def plans
      json_response['pages'].map { |page| page['plan'] }
    end

    def ctas
      json_response['pages'].to_h { |page| [page['plan'], page['cta']&.dig('type')] }
    end

    context 'on GitLab.com', :saas_gitlab_com_subscriptions do
      before do
        allow_next_instance_of(GitlabSubscriptions::FetchSubscriptionPlansService) do |service|
          allow(service).to receive(:execute).and_return([Hashie::Mash.new(id: 'ultimate-id', code: 'ultimate')])
        end
      end

      it 'returns both pages with upgrade CTAs for a Free group owner', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['current_plan_context']).to include(
          'deployment' => 'saas', 'current_plan' => 'free', 'base_plan' => 'free', 'trial' => false
        )
        expect(plans).to eq(%w[premium ultimate])
        expect(ctas).to eq('premium' => 'upgrade', 'ultimate' => 'upgrade')
        expect(json_response['pages'].pluck('notice')).to all(be_nil)
      end

      it 'gives each page its title and subtitle' do
        request

        expect(json_response['pages']).to all(include('title' => be_present, 'subtitle' => be_present))
      end

      context 'with the Registration Features flag enabled' do
        before do
          stub_feature_flags(feature_catalog_registration_features_page: true)
          stub_application_setting(usage_ping_features_enabled: false)
        end

        it 'leaves out the Registration Features page, which is self-managed only' do
          request

          expect(plans).to eq(%w[premium ultimate])
        end
      end

      it 'includes the compute minutes highlight' do
        request

        expect(json_response['pages'].first['highlights'].pluck('id')).to include('compute_minutes_premium')
      end

      context 'with an active Ultimate trial' do
        before do
          create(:gitlab_subscription, :active_trial, :ultimate_trial, namespace: owned_group)
        end

        it 'compares against Free and returns both pages', :aggregate_failures do
          request

          expect(json_response['current_plan_context']).to include(
            'current_plan' => 'ultimate', 'base_plan' => 'free', 'trial' => true
          )
          expect(plans).to eq(%w[premium ultimate])
        end
      end

      context 'with a Premium subscription' do
        before do
          create(:gitlab_subscription, :premium, namespace: owned_group)
        end

        it 'returns only the Ultimate page with the in-place upgrade', :aggregate_failures do
          request

          expect(plans).to eq(%w[ultimate])
          expect(ctas).to eq('ultimate' => 'upgrade')
          expect(json_response['pages'].first['cta']['url']).to include("/gitlab/namespaces/#{owned_group.id}/upgrade/")
        end

        it 'compares compute minutes against Premium' do
          request

          highlights = json_response['pages'].first['highlights']
          highlight = highlights.find { |item| item['id'] == 'compute_minutes_ultimate' }

          expect(highlight['description'])
            .to eq('Get 50,000 compute minutes a month, up from 10,000 minutes on Premium')
        end
      end

      context 'with an Ultimate subscription' do
        before do
          create(:gitlab_subscription, :ultimate, namespace: owned_group)
        end

        it 'returns 404, since there are no pages to upgrade to' do
          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the viewer is not an owner' do
        let(:current_user) { user }

        it 'returns the pages without a CTA', :aggregate_failures do
          request

          expect(plans).to eq(%w[premium ultimate])
          expect(json_response['pages'].pluck('cta')).to all(be_nil)
        end
      end

      context 'when the viewer is a Minimal Access member of the top-level group' do
        let_it_be(:minimal_access_user) { create(:user) }

        let(:current_user) { minimal_access_user }
        let(:params) { { panel: 'group', resource_id: owned_group.id } }

        before_all do
          create(:group_member, :minimal_access, source: owned_group, user: minimal_access_user)
        end

        before do
          stub_licensed_features(minimal_access_role: true)
        end

        it 'returns 404 even though the viewer can read the group', :aggregate_failures do
          expect(Ability.allowed?(minimal_access_user, :read_group, owned_group)).to be(true)

          request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'on self-managed', :enable_admin_mode do
      let_it_be(:admin) { create(:admin) }

      let(:current_user) { admin }

      before do
        allow(License).to receive_messages(current: nil, billable_license: nil)
      end

      it 'returns both pages with purchase CTAs for an admin without a license', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['current_plan_context']).to include(
          'deployment' => 'self_managed', 'current_plan' => 'free', 'base_plan' => 'free'
        )
        expect(plans).to eq(%w[premium ultimate])
        expect(ctas).to eq('premium' => 'upgrade', 'ultimate' => 'upgrade')
      end

      it 'leaves out the compute minutes highlights' do
        request

        expect(json_response['pages'].flat_map { |page| page['highlights'] }.map { |item| item['id'] })
          .not_to include('compute_minutes_premium', 'compute_minutes_ultimate')
      end

      context 'with a Premium cloud license' do
        let(:license) { build_stubbed(:license, cloud: true, plan: License::PREMIUM_PLAN) }

        before do
          allow(license).to receive_messages(trial?: false, expired?: false, subscription_name: 'A-S00012345')
          allow(License).to receive_messages(current: license, billable_license: license)
        end

        it 'returns only the Ultimate page with the subscription upgrade', :aggregate_failures do
          request

          expect(plans).to eq(%w[ultimate])
          expect(json_response['pages'].first['cta']).to include('type' => 'upgrade')
          expect(json_response['pages'].first['cta']['url']).to include('/subscriptions/A-S00012345/upgrade/new')
        end
      end

      context 'when the viewer is not an admin' do
        let(:current_user) { owner }

        it 'returns the pages without a CTA', :aggregate_failures do
          request

          expect(plans).to eq(%w[premium ultimate])
          expect(json_response['pages'].pluck('cta')).to all(be_nil)
        end
      end

      context 'with the Registration Features page' do
        let(:registration_page) { json_response['pages'].first }

        before do
          stub_feature_flags(feature_catalog_registration_features_page: true)
          stub_application_setting(usage_ping_features_enabled: false)
        end

        it 'returns it first, without a notice, asking an admin to turn Registration Features on',
          :aggregate_failures do
          request

          expect(plans).to eq(%w[registration_features premium ultimate])
          expect(registration_page).to include(
            'entry_title' => 'Registration Features Program', 'title' => 'Registration Features Program',
            'notice' => nil
          )
          expect(registration_page['cta']).to eq(
            'type' => 'turn_on_registration_features', 'text' => 'Turn on Registration Features',
            'url' => '/admin/application_settings/metrics_and_profiling#js-usage-settings'
          )
        end

        it 'keeps the upgrade CTAs on the tier pages' do
          request

          expect(ctas).to include('premium' => 'upgrade', 'ultimate' => 'upgrade')
        end

        context 'when the viewer is not an admin' do
          let(:current_user) { owner }

          it 'links to the Registration Features docs in a new tab' do
            request

            expect(registration_page['cta']).to eq(
              'type' => 'learn_more', 'text' => 'Learn more',
              'aria_label' => 'Learn more about registration features (opens in a new tab)',
              'url' => '/help/administration/settings/usage_statistics.md#registration-features-program',
              'new_tab' => true
            )
          end
        end

        context 'when Registration Features are on' do
          before do
            stub_application_setting(usage_ping_features_enabled: true)
          end

          it 'leaves the page out' do
            request

            expect(plans).to eq(%w[premium ultimate])
          end
        end

        context 'with a Premium cloud license' do
          let(:license) { build_stubbed(:license, cloud: true, plan: License::PREMIUM_PLAN) }

          before do
            allow(license).to receive_messages(trial?: false, expired?: false, subscription_name: 'A-S00012345')
            allow(License).to receive_messages(current: license, billable_license: license)
          end

          it 'leaves the page out' do
            request

            expect(plans).to eq(%w[ultimate])
          end
        end

        context 'with a Free instance on an Ultimate trial' do
          let(:license) { build_stubbed(:license, plan: License::ULTIMATE_PLAN) }

          before do
            allow(license).to receive_messages(trial?: true, expired?: false)
            allow(License).to receive_messages(current: license, billable_license: nil)
          end

          it 'leaves the page out, since the trial already unlocks these features' do
            request

            expect(plans).not_to include('registration_features')
          end
        end

        context 'when gitlab.rb turns Service Ping off' do
          before do
            stub_config_setting(usage_ping_enabled: false)
          end

          it 'leaves the page out' do
            request

            expect(plans).to eq(%w[premium ultimate])
          end
        end
      end
    end
  end
end
