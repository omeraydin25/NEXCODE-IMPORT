# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Security::ConfigurationHelper, feature_category: :security_testing_configuration do
  let_it_be_with_refind(:group) { create(:group) }
  let_it_be_with_refind(:user) { create(:user) }

  before do
    allow(helper).to receive_messages(current_user: user, can?: false)
  end

  describe '#group_security_configuration_data' do
    let(:group) { build_stubbed(:group) }

    subject(:group_security_configuration_data) do
      helper.group_security_configuration_data(group)
    end

    before do
      allow(helper).to receive(:scan_coverage_banner_payload).and_return(nil)
      allow(::Ability).to receive(:allowed?).and_call_original
      allow(::Ability).to receive(:allowed?).with(user, :read_secret, group).and_return(false)
      allow(::Security::NavIndicator).to receive(:show_new_labels?).and_return(true)
      allow(::Ai::Catalog::FoundationalFlow::BlSecurity::Definition)
        .to receive(:spotlight_eligible_for?).and_return(false)
    end

    it 'builds correct hash' do
      expect(group_security_configuration_data).to eq({
        namespace_id: group.root_ancestor.id,
        group_id: group.id,
        group_full_path: group.full_path,
        group_name: group.name,
        root_group_name: group.name,
        security_inventory_path: group_security_inventory_path(group),
        can_read_attributes: 'false',
        can_manage_attributes: 'false',
        can_read_scan_profiles: 'false',
        can_apply_profiles: 'false',
        can_improve_scan_coverage_with_agent: 'false',
        can_admin_root_group: 'false',
        scan_coverage_banner: 'null',
        show_new_labels: 'true',
        duo_settings_path: nil,
        credits_usage_path: nil,
        group_owners_path: group_group_members_path(group.root_ancestor, max_role: "static-#{Gitlab::Access::OWNER}"),
        show_blsa_spotlight: 'false',
        root_group_id: group.root_ancestor.id,
        can_read_secrets: 'false'
      })
    end

    describe 'can_improve_scan_coverage_with_agent' do
      let(:authorizer) { instance_double(::Ai::UserAuthorizer) }

      before do
        allow(helper).to receive(:can?).with(user, :apply_security_scan_profiles, group).and_return(true)
        allow(::Ai::UserAuthorizer).to receive(:for).with(user).and_return(authorizer)
        allow(authorizer).to receive(:foundational_agent_available?)
          .with('security_analyst_agent', group).and_return(true)
      end

      it 'is true when the user can apply profiles and the Security Analyst agent is available' do
        expect(group_security_configuration_data).to include(can_improve_scan_coverage_with_agent: 'true')
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(security_analyst_scan_coverage_button: false)
        end

        it 'is false' do
          expect(group_security_configuration_data).to include(can_improve_scan_coverage_with_agent: 'false')
        end
      end

      context 'when the user cannot apply scan profiles' do
        before do
          allow(helper).to receive(:can?).with(user, :apply_security_scan_profiles, group).and_return(false)
        end

        it 'is false' do
          expect(group_security_configuration_data).to include(can_improve_scan_coverage_with_agent: 'false')
        end
      end

      context 'when the Security Analyst agent is not available' do
        before do
          allow(authorizer).to receive(:foundational_agent_available?)
            .with('security_analyst_agent', group).and_return(false)
        end

        it 'is false' do
          expect(group_security_configuration_data).to include(can_improve_scan_coverage_with_agent: 'false')
        end
      end
    end

    context 'when the user can read secrets' do
      before do
        allow(::Ability).to receive(:allowed?).with(user, :read_secret, group).and_return(true)
        allow(group).to receive(:secrets_manager).and_return(nil)
      end

      it 'sets can_read_secrets to false when the user cannot set up the secrets manager' do
        expect(group_security_configuration_data).to include(can_read_secrets: 'false')
      end

      context 'when the secrets manager is active' do
        before do
          allow(group).to receive(:secrets_manager)
            .and_return(instance_double(SecretsManagement::GroupSecretsManager, active?: true))
        end

        it 'sets can_read_secrets to true' do
          expect(group_security_configuration_data).to include(can_read_secrets: 'true')
        end
      end

      %i[start_secrets_manager_trial enable_secrets_manager_add_on provision_secrets_manager].each do |ability|
        context "when the user has #{ability}" do
          before do
            allow(::Ability).to receive(:allowed?).with(user, ability, group).and_return(true)
          end

          it 'sets can_read_secrets to true' do
            expect(group_security_configuration_data).to include(can_read_secrets: 'true')
          end
        end
      end
    end

    context 'when the user can set up the secrets manager but cannot read secrets' do
      before do
        allow(::Ability).to receive(:allowed?).with(user, :provision_secrets_manager, group).and_return(true)
      end

      it 'sets can_read_secrets to false' do
        expect(group_security_configuration_data).to include(can_read_secrets: 'false')
      end
    end

    describe 'credits_usage_path' do
      let(:dashboard_path) { '/groups/my-group/-/settings/gitlab_credits_dashboard' }

      before do
        allow(helper).to receive(:gitlab_credits_dashboard_path).with(group).and_return(dashboard_path)
      end

      it 'is not set when the user cannot read usage quotas' do
        expect(group_security_configuration_data).to include(credits_usage_path: nil)
      end

      context 'when the user can read usage quotas' do
        before do
          allow(helper).to receive(:can?).with(user, :read_usage_quotas, group).and_return(true)
        end

        it 'links to the GitLab Credits dashboard' do
          expect(group_security_configuration_data).to include(credits_usage_path: dashboard_path)
        end

        context 'when the GitLab Credits dashboard is unavailable' do
          let(:dashboard_path) { nil }

          it 'is not set' do
            expect(group_security_configuration_data).to include(credits_usage_path: nil)
          end
        end
      end

      context 'when the user is an Owner of the group' do
        let(:group) { create(:group, owners: user) }

        before do
          allow(helper).to receive(:can?).with(user, :read_usage_quotas, group).and_call_original
        end

        it 'links to the GitLab Credits dashboard' do
          expect(group_security_configuration_data).to include(credits_usage_path: dashboard_path)
        end
      end

      context 'when the user is a Maintainer of the group' do
        let(:group) { create(:group, maintainers: user) }

        before do
          allow(helper).to receive(:can?).with(user, :read_usage_quotas, group).and_call_original
        end

        it 'is not set' do
          expect(group_security_configuration_data).to include(credits_usage_path: nil)
        end
      end

      context 'when the group is a subgroup' do
        let(:root_group) { build_stubbed(:group) }
        let(:group) { build_stubbed(:group, parent: root_group) }

        before do
          allow(helper).to receive(:gitlab_credits_dashboard_path).with(group).and_return(nil)
          allow(helper).to receive(:gitlab_credits_dashboard_path).with(root_group).and_return(dashboard_path)
          allow(helper).to receive(:can?).with(user, :read_usage_quotas, root_group).and_return(true)
        end

        it 'links to the top-level group dashboard' do
          expect(group_security_configuration_data).to include(credits_usage_path: dashboard_path)
        end
      end
    end

    context 'when the New labels are not shown' do
      before do
        allow(::Security::NavIndicator).to receive(:show_new_labels?).and_return(false)
      end

      it 'turns the New labels off' do
        expect(group_security_configuration_data).to include(show_new_labels: 'false')
      end
    end

    context 'when the spotlight is eligible and not dismissed' do
      before do
        allow(::Ai::Catalog::FoundationalFlow::BlSecurity::Definition)
          .to receive(:spotlight_eligible_for?).and_return(true)
      end

      it 'shows the spotlight' do
        expect(group_security_configuration_data[:show_blsa_spotlight]).to eq('true')
      end

      context 'when the coverage banner is showing' do
        before do
          allow(helper).to receive(:scan_coverage_banner_payload).and_return({ title: 'x' })
        end

        it 'hides the spotlight so the two banners do not stack' do
          expect(group_security_configuration_data[:show_blsa_spotlight]).to eq('false')
        end
      end

      context 'when the user already dismissed it at the root group' do
        before do
          allow(user).to receive(:dismissed_callout_for_group?)
            .with(feature_name: :blsa_mythos_access_spotlight, group: group.root_ancestor)
            .and_return(true)
        end

        it 'hides the spotlight' do
          expect(group_security_configuration_data[:show_blsa_spotlight]).to eq('false')
        end
      end
    end

    context 'when the user can administer the top-level group' do
      let(:root_group) { create(:group, owners: user) }
      let(:group) { create(:group, parent: root_group) }

      it 'marks the user as an admin and links to GitLab Duo settings' do
        expect(group_security_configuration_data).to include(
          can_admin_root_group: 'true',
          duo_settings_path: root_group.duo_settings_path
        )
      end
    end

    context 'when the user is a Maintainer of the top-level group' do
      let(:root_group) { create(:group, maintainers: user) }
      let(:group) { create(:group, parent: root_group) }

      it 'does not mark the user as an admin or link to GitLab Duo settings' do
        expect(group_security_configuration_data).to include(
          can_admin_root_group: 'false',
          duo_settings_path: nil
        )
      end
    end

    context 'with a nested subgroup' do
      let(:subgroup) { build_stubbed(:group, parent: group) }
      let(:nested_subgroup) { build_stubbed(:group, parent: subgroup) }

      it 'names the root ancestor rather than a closer parent' do
        expect(helper.group_security_configuration_data(nested_subgroup)).to include(
          group_name: nested_subgroup.name,
          root_group_name: group.name,
          group_owners_path: group_group_members_path(group, max_role: "static-#{Gitlab::Access::OWNER}")
        )
      end
    end

    context 'when a scan coverage banner payload is present' do
      let(:payload) { { variant: 'tip', title: 'Title', message: 'Message', cta_text: 'CTA', cta_url: '/path' } }

      before do
        allow(helper).to receive(:scan_coverage_banner_payload).and_return(payload)
      end

      it 'serializes the payload as camelCase JSON' do
        json = Gitlab::Json::SafeParser.parse(group_security_configuration_data[:scan_coverage_banner])

        expect(json).to eq({
          'variant' => 'tip', 'title' => 'Title', 'message' => 'Message', 'ctaText' => 'CTA', 'ctaUrl' => '/path'
        })
      end
    end

    context 'when the scan coverage banner payload is nil' do
      it 'serializes to the JSON literal null', :aggregate_failures do
        expect(group_security_configuration_data[:scan_coverage_banner]).to eq('null')
        expect(Gitlab::Json::SafeParser.parse(group_security_configuration_data[:scan_coverage_banner])).to be_nil
      end
    end
  end

  describe '#scan_coverage_banner_payload' do
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }
    let_it_be(:developer) { create(:user, developer_of: group) }

    let(:payload) { { variant: 'tip', message: 'test', cta_text: 'Set up scanning', cta_url: '/test' } }

    before do
      allow_next_instance_of(Security::ScanCoverageBanners::GenerateContentService) do |service|
        allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: payload))
      end
    end

    context 'when the user is a Maintainer and the group is licensed' do
      before do
        allow(helper).to receive(:current_user).and_return(maintainer)
        stub_licensed_features(security_scan_profiles: true)
      end

      it 'returns the generated payload' do
        expect(helper.scan_coverage_banner_payload(group)).to eq(payload)
      end
    end

    context 'when the user is only a Developer' do
      before do
        allow(helper).to receive(:current_user).and_return(developer)
        stub_licensed_features(security_scan_profiles: true)
      end

      it 'returns nil' do
        expect(helper.scan_coverage_banner_payload(group)).to be_nil
      end
    end

    context 'when the user is a Security Manager (custom role) on the group' do
      let_it_be(:security_manager) { create(:user, security_manager_of: group) }

      before do
        allow(helper).to receive(:current_user).and_return(security_manager)
        stub_licensed_features(security_scan_profiles: true)
      end

      it 'returns the generated payload' do
        expect(helper.scan_coverage_banner_payload(group)).to eq(payload)
      end
    end

    context 'when the security_profile_banner feature flag is disabled' do
      before do
        stub_feature_flags(security_profile_banner: false)
        allow(helper).to receive(:current_user).and_return(maintainer)
        stub_licensed_features(security_scan_profiles: true)
      end

      it 'returns nil without calling the generate service', :aggregate_failures do
        expect(Security::ScanCoverageBanners::GenerateContentService).not_to receive(:new)
        expect(helper.scan_coverage_banner_payload(group)).to be_nil
      end
    end

    context 'when the group is not licensed' do
      before do
        allow(helper).to receive(:current_user).and_return(maintainer)
        stub_licensed_features(security_scan_profiles: false)
      end

      it 'returns nil without calling the generate service', :aggregate_failures do
        expect(Security::ScanCoverageBanners::GenerateContentService).not_to receive(:new)
        expect(helper.scan_coverage_banner_payload(group)).to be_nil
      end
    end

    context 'when the generate service fails' do
      before do
        allow(helper).to receive(:current_user).and_return(maintainer)
        stub_licensed_features(security_scan_profiles: true)
        allow_next_instance_of(Security::ScanCoverageBanners::GenerateContentService) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'Group has no projects'))
        end
      end

      it 'returns nil' do
        expect(helper.scan_coverage_banner_payload(group)).to be_nil
      end
    end

    context 'when the Maintainer dismissed the banner' do
      let_it_be_with_refind(:dismissing_maintainer) { create(:user, maintainer_of: group) }

      before do
        allow(helper).to receive(:current_user).and_return(dismissing_maintainer)
        stub_licensed_features(security_scan_profiles: true)
      end

      context 'when within the snooze period' do
        before_all do
          create(:group_callout,
            user: dismissing_maintainer,
            group: group,
            feature_name: :scan_coverage_recommendation_banner,
            dismissed_at: 34.days.ago)
        end

        it 'returns nil without calling the generate service', :aggregate_failures do
          expect(Security::ScanCoverageBanners::GenerateContentService).not_to receive(:new)
          expect(helper.scan_coverage_banner_payload(group)).to be_nil
        end
      end

      context 'when outside the snooze period' do
        before_all do
          create(:group_callout,
            user: dismissing_maintainer,
            group: group,
            feature_name: :scan_coverage_recommendation_banner,
            dismissed_at: 36.days.ago)
        end

        it 'returns the generated payload' do
          expect(helper.scan_coverage_banner_payload(group)).to eq(payload)
        end
      end
    end

    context 'when the group passed in is a subgroup' do
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:subgroup_maintainer) { create(:user, maintainer_of: subgroup) }

      before do
        allow(helper).to receive(:current_user).and_return(subgroup_maintainer)
        stub_licensed_features(security_scan_profiles: true)
      end

      it 'evaluates the ability and builds the payload against the subgroup, not its root ancestor',
        :aggregate_failures do
        expect_next_instance_of(Security::ScanCoverageBanners::GenerateContentService, subgroup) do |service|
          allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: payload))
        end

        expect(helper.scan_coverage_banner_payload(subgroup)).to eq(payload)
      end
    end
  end
end
