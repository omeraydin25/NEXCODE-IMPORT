# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Projects::DuoAgentsPlatformHelper, feature_category: :duo_agent_platform do
  include Rails.application.routes.url_helpers
  include Devise::Test::ControllerHelpers

  let_it_be(:group) { build_stubbed(:group, name: 'Test Group') }
  let_it_be(:project) { build_stubbed(:project, name: 'Test Project', group: group) }
  let_it_be(:user) { build_stubbed(:user) }

  shared_examples 'returns duo settings data for group admin' do
    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :admin_group, group).and_return(true)
    end

    it 'returns duo_settings_path and duo_settings_root_ancestor_name' do
      expect(helper_data).to include(
        duo_settings_path: group.duo_settings_path,
        duo_settings_root_ancestor_name: "Test Group"
      )
    end
  end

  shared_examples 'hides the no-credits state from an admin outside the top-level group' do
    context 'when an admin outside the top-level group views it on GitLab.com', :saas_gitlab_com_subscriptions do
      before do
        allow(user).to receive(:can_admin_all_resources?).and_return(true)
        allow(::Ai::UserAuthorizer).to receive(:for).with(user)
          .and_return(instance_double(::Ai::UserAuthorizer, governing_namespace: nil))
      end

      it 'reports credits as available without running the viewer credit check', :aggregate_failures do
        expect(::Gitlab::Llm::DuoChat).not_to receive(:new)

        expect(helper_data).to include(credits_available: 'true', usage_billing_forbidden: 'false')
      end
    end
  end

  before do
    helper.instance_variable_set(:@project, project)
    allow(ProductAnalyticsHelpers).to receive(:ai_impact_dashboard_globally_available?).and_return(true)
    allow(helper).to receive(:current_user).and_return(user)

    allow(group).to receive_messages(
      duo_beta_flows_enabled?: true,
      duo_custom_agents_enabled: true,
      duo_custom_flows_enabled: true,
      duo_external_agents_enabled: true
    )
  end

  describe '#duo_agents_platform_data' do
    subject(:helper_data) { helper.duo_agents_platform_data(project) }

    before do
      allow(helper).to receive(:project_automate_path).with(project).and_return('/test-project/-/automate')
      allow(helper).to receive(:project_analytics_dashboards_path)
                         .with(project, vueroute: 'duo_and_sdlc_trends')
                         .and_return('/test-project/-/analytics/dashboards/duo_and_sdlc_trends')

      # Mock DuoChat to return credits available by default
      allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
        allow(instance).to receive_messages(credits_available?: true, usage_billing_forbidden?: false)
      end

      allow(::Ai::Catalog).to receive(:user_can_access_experimental_and_beta_features?).with(user).and_return(true)
    end

    it 'returns the expected data hash', :aggregate_failures do
      expected_data = {
        agents_platform_base_route: '/test-project/-/automate',
        root_group_id: project.root_namespace.id,
        project_path: project.full_path,
        project_id: project.id,
        explore_ai_catalog_agents_path: '/explore/ai-catalog/agents',
        explore_ai_catalog_flows_path: '/explore/ai-catalog/flows',
        explore_ai_catalog_skills_path: '/explore/ai-catalog/skills',
        ai_impact_dashboard_enabled: 'true',
        credits_available: 'true',
        usage_billing_forbidden: 'false',
        instance_beta_features_enabled: 'true',
        duo_scheduled_triggers_enabled: 'true',
        duo_scheduled_triggers_settings_path: nil,
        ai_impact_dashboard_path: '/test-project/-/analytics/dashboards/duo_and_sdlc_trends',
        duo_beta_features_enabled: 'true',
        duo_custom_agents_enabled: 'true',
        duo_custom_flows_enabled: 'true',
        duo_external_agents_enabled: 'true',
        duo_settings_path: nil,
        duo_settings_root_ancestor_name: "Test Group",
        on_free_plan: 'false',
        can_purchase_credits: 'false',
        buy_credits_path: nil,
        learn_about_credits_path: helper.help_page_url('subscriptions/gitlab_credits.md',
          anchor: 'buy-gitlab-credits'),
        user_timezone: nil
      }

      expect(helper_data.except(:timezone_data)).to eq(expected_data)
      expect(helper_data[:timezone_data]).to eq(helper.timezone_data_with_unique_identifiers.to_json)
    end

    it_behaves_like 'returns duo settings data for group admin'

    context 'when beta features are disabled' do
      before do
        allow(::Ai::Catalog).to receive(:user_can_access_experimental_and_beta_features?).with(user).and_return(false)
      end

      it 'returns instance_beta_features_enabled as false' do
        expect(helper_data).to include(instance_beta_features_enabled: 'false')
      end
    end

    context 'when scheduled triggers are disabled' do
      before do
        allow(project).to receive(:duo_scheduled_triggers_enabled).and_return(false)
      end

      it 'returns duo_scheduled_triggers_enabled as false' do
        expect(helper_data).to include(duo_scheduled_triggers_enabled: 'false')
      end
    end

    context 'when experiment and beta features are turned off for the root ancestor' do
      before do
        allow(group).to receive(:duo_beta_flows_enabled?).and_return(false)
      end

      it 'returns duo_beta_features_enabled as false' do
        expect(helper_data).to include(duo_beta_features_enabled: 'false')
      end
    end

    describe 'duo_scheduled_triggers_settings_path' do
      subject(:path) { helper_data[:duo_scheduled_triggers_settings_path] }

      before do
        allow(project.project_setting)
          .to receive(:duo_scheduled_triggers_enabled_locked?).and_return(locked)
        allow(helper).to receive(:can?).and_call_original
        allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(can_update)
      end

      context 'when the user can change the setting on the project' do
        let(:locked) { false }
        let(:can_update) { true }

        it 'points at the project settings rather than the group' do
          expect(path).to eq(helper.edit_project_path(project, anchor: 'js-gitlab-duo-settings'))
        end
      end

      context 'when an ancestor or the instance locked the setting' do
        let(:locked) { true }
        let(:can_update) { true }

        it 'is nil, so the group settings stay the only way out' do
          expect(path).to be_nil
        end
      end

      context 'when the user cannot update Duo settings for the project' do
        let(:locked) { false }
        let(:can_update) { false }

        it { is_expected.to be_nil }
      end
    end

    context 'when project is personal' do
      let_it_be(:project) { build_stubbed(:project, :in_user_namespace) }

      it 'returns root_group_id as nil and correct duo settings fields' do
        expect(helper_data).to include(
          root_group_id: nil,
          project_id: project.id,
          project_path: project.full_path,
          duo_settings_path: nil,
          duo_settings_root_ancestor_name: project.root_ancestor.name
        )
      end
    end

    it_behaves_like 'hides the no-credits state from an admin outside the top-level group'

    context 'when AI impact dashboard is not available' do
      before do
        allow(ProductAnalyticsHelpers).to receive(:ai_impact_dashboard_globally_available?).and_return(false)
      end

      it 'returns ai_impact_dashboard_enabled as false and ai_impact_dashboard_path as nil' do
        expect(helper_data).to include(
          ai_impact_dashboard_enabled: 'false',
          ai_impact_dashboard_path: nil
        )
      end
    end
  end

  describe '#duo_agents_group_data' do
    subject(:helper_data) { helper.duo_agents_group_data(group) }

    before do
      allow(helper).to receive(:group_automate_path).with(group).and_return('/test-group/-/automate')
      allow(helper).to receive(:group_analytics_dashboards_path)
                         .with(group, vueroute: 'duo_and_sdlc_trends')
                         .and_return('/groups/test_group/-/analytics/dashboards/duo_and_sdlc_trends')

      # Mock DuoChat to return credits available by default
      allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
        allow(instance).to receive_messages(credits_available?: true, usage_billing_forbidden?: false)
      end

      allow(::Ai::Catalog).to receive(:user_can_access_experimental_and_beta_features?).with(user).and_return(true)
      allow(group).to receive(:duo_scheduled_triggers_enabled).and_return(true)
    end

    it 'returns the expected data hash', :aggregate_failures do
      expected_data = {
        agents_platform_base_route: '/test-group/-/automate',
        group_path: group.full_path,
        group_id: group.id,
        group_name: group.full_name,
        explore_ai_catalog_agents_path: '/explore/ai-catalog/agents',
        explore_ai_catalog_flows_path: '/explore/ai-catalog/flows',
        ai_impact_dashboard_enabled: 'true',
        credits_available: 'true',
        usage_billing_forbidden: 'false',
        instance_beta_features_enabled: 'true',
        duo_scheduled_triggers_enabled: 'true',
        ai_impact_dashboard_path: '/groups/test_group/-/analytics/dashboards/duo_and_sdlc_trends',
        duo_beta_features_enabled: 'true',
        duo_custom_agents_enabled: 'true',
        duo_custom_flows_enabled: 'true',
        duo_external_agents_enabled: 'true',
        duo_settings_path: nil,
        duo_settings_root_ancestor_name: "Test Group",
        on_free_plan: 'false',
        can_purchase_credits: 'false',
        buy_credits_path: nil,
        learn_about_credits_path: helper.help_page_url('subscriptions/gitlab_credits.md',
          anchor: 'buy-gitlab-credits')
      }

      expect(helper_data).to eq(expected_data)
    end

    context 'when scheduled triggers are disabled' do
      before do
        allow(group).to receive(:duo_scheduled_triggers_enabled).and_return(false)
      end

      it 'returns duo_scheduled_triggers_enabled as false' do
        expect(helper_data).to include(duo_scheduled_triggers_enabled: 'false')
      end
    end

    context 'when experiment and beta features are turned off for the root ancestor' do
      before do
        allow(group).to receive(:duo_beta_flows_enabled?).and_return(false)
      end

      it 'returns duo_beta_features_enabled as false' do
        expect(helper_data).to include(duo_beta_features_enabled: 'false')
      end
    end

    it 'omits schedule trigger data, which groups do not expose' do
      expect(helper_data.keys).not_to include(:timezone_data, :user_timezone)
    end

    it_behaves_like 'returns duo settings data for group admin'

    context 'when beta features are disabled' do
      before do
        allow(::Ai::Catalog).to receive(:user_can_access_experimental_and_beta_features?).with(user).and_return(false)
      end

      it 'returns instance_beta_features_enabled as false' do
        expect(helper_data).to include(instance_beta_features_enabled: 'false')
      end
    end

    it_behaves_like 'hides the no-credits state from an admin outside the top-level group'

    context 'when AI impact dashboard is not available' do
      before do
        allow(ProductAnalyticsHelpers).to receive(:ai_impact_dashboard_globally_available?).and_return(false)
      end

      it 'returns ai_impact_dashboard_enabled as false and ai_impact_dashboard_path as nil' do
        expect(helper_data).to include(
          ai_impact_dashboard_enabled: 'false',
          ai_impact_dashboard_path: nil
        )
      end
    end
  end

  describe '#dap_identity_verification_required?' do
    subject(:dap_identity_verification_required) { helper.dap_identity_verification_required?(group) }

    before do
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:dap_identity_verification_required?).with(group).and_return(true)
      end
    end

    it { is_expected.to be(true) }

    context 'when there is no current user' do
      before do
        allow(helper).to receive(:current_user).and_return(nil)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#duo_agents_platform_identity_verification_data' do
    subject(:iv_data) { helper.duo_agents_platform_identity_verification_data(group) }

    before do
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:dap_identity_verification_required?).with(group).and_return(required)
      end
    end

    context 'when verification is required' do
      let(:required) { true }

      it 'returns the required flag and the verification path' do
        expect(iv_data).to eq(
          identity_verification_required: 'true',
          identity_verification_path: helper.identity_verification_path
        )
      end
    end

    context 'when verification is not required' do
      let(:required) { false }

      it { expect(iv_data).to include(identity_verification_required: 'false') }
    end

    context 'when there is no current user' do
      let(:required) { true }

      before do
        allow(helper).to receive(:current_user).and_return(nil)
      end

      it { expect(iv_data).to include(identity_verification_required: 'false') }
    end
  end

  describe '#duo_agents_empty_state_data' do
    subject(:empty_state_data) { helper.send(:duo_agents_empty_state_data, project) }

    let(:learn_path) do
      helper.help_page_url('subscriptions/gitlab_credits.md', anchor: 'buy-gitlab-credits')
    end

    let(:billing_namespace) { group }

    before do
      allow(::Gitlab::Saas).to receive(:feature_available?)
        .with(:gitlab_com_subscriptions).and_return(true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:governing_namespace).with(project).and_return(billing_namespace)
      end
    end

    context 'when not on GitLab.com' do
      before do
        allow(::Gitlab::Saas).to receive(:feature_available?)
          .with(:gitlab_com_subscriptions).and_return(false)
      end

      it 'reports a non-free plan and omits the buy-credits path' do
        expect(empty_state_data).to eq(
          on_free_plan: 'false',
          can_purchase_credits: 'false',
          buy_credits_path: nil,
          learn_about_credits_path: learn_path
        )
      end
    end

    context 'when the governing namespace is a group on a free plan' do
      before do
        allow(group).to receive(:free_plan?).and_return(true)
      end

      it 'exposes the buy-credits path for a user who can buy' do
        allow(helper).to receive(:can?).with(user, :edit_billing, group).and_return(true)

        expect(empty_state_data).to include(
          on_free_plan: 'true',
          can_purchase_credits: 'true',
          buy_credits_path: ::Gitlab::Routing.url_helpers
            .subscription_portal_gitlab_com_purchase_credits_url(group.id)
        )
      end

      it 'omits the buy-credits path for a user who can only read billing' do
        allow(helper).to receive(:can?).with(user, :edit_billing, group).and_return(false)

        expect(empty_state_data).to include(
          can_purchase_credits: 'false',
          buy_credits_path: nil
        )
      end
    end

    context 'when the governing namespace differs from the project root ancestor' do
      let(:billing_namespace) { build_stubbed(:group) }

      it 'resolves the plan through the governing namespace, not the project root' do
        allow(group).to receive(:free_plan?).and_return(true)
        allow(billing_namespace).to receive(:free_plan?).and_return(false)

        expect(empty_state_data).to include(on_free_plan: 'false')
      end
    end

    context 'when the governing namespace is not a group' do
      let(:billing_namespace) { build_stubbed(:namespace) }

      before do
        allow(billing_namespace).to receive(:free_plan?).and_return(true)
      end

      it 'reports the free plan but does not offer a purchase' do
        expect(empty_state_data).to include(
          on_free_plan: 'true',
          can_purchase_credits: 'false',
          buy_credits_path: nil
        )
      end
    end

    context 'when there is no governing namespace' do
      let(:billing_namespace) { nil }

      it 'reports a non-free plan and omits the buy-credits path' do
        expect(empty_state_data).to include(
          on_free_plan: 'false',
          can_purchase_credits: 'false',
          buy_credits_path: nil
        )
      end
    end
  end

  describe '#credits_available?' do
    context 'when container is a Project' do
      it 'returns true when DuoChat has credits available' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:credits_available?).and_return(true)
        end

        expect(helper.send(:credits_available?, project)).to be true
      end

      it 'returns false when DuoChat has no credits available' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:credits_available?).and_return(false)
        end

        expect(helper.send(:credits_available?, project)).to be false
      end
    end

    context 'when container is a Group' do
      it 'returns true when DuoChat has credits available' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:credits_available?).and_return(true)
        end

        expect(helper.send(:credits_available?, group)).to be true
      end

      it 'returns false when DuoChat has no credits available' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:credits_available?).and_return(false)
        end

        expect(helper.send(:credits_available?, group)).to be false
      end
    end
  end

  describe '#skip_credits_check_for_non_member_admin?' do
    using RSpec::Parameterized::TableSyntax

    subject { helper.send(:skip_credits_check_for_non_member_admin?, container) }

    let(:admin) { build_stubbed(:admin) }
    let(:personal_project) { build_stubbed(:project, namespace: build_stubbed(:user_namespace)) }
    let(:subgroup_project) { build_stubbed(:project, group: build_stubbed(:group, parent: group)) }
    let(:own_duo_namespace) { build_stubbed(:group) }

    before do
      allow(helper).to receive(:current_user).and_return(viewer)
      allow(::Ai::UserAuthorizer).to receive(:for).with(viewer)
        .and_return(instance_double(::Ai::UserAuthorizer, governing_namespace: governing_namespace))
    end

    context 'when an admin views it on GitLab.com', :saas_gitlab_com_subscriptions, :enable_admin_mode do
      let(:viewer) { admin }

      where(:container, :governing_namespace, :expected) do
        ref(:project)          | nil                     | true
        ref(:project)          | ref(:own_duo_namespace) | true
        ref(:project)          | ref(:group)             | false
        ref(:group)            | nil                     | true
        ref(:group)            | ref(:own_duo_namespace) | true
        ref(:group)            | ref(:group)             | false
        ref(:subgroup_project) | nil                     | true
        ref(:subgroup_project) | ref(:group)             | false
        ref(:personal_project) | nil                     | false
        ref(:personal_project) | ref(:own_duo_namespace) | false
      end

      with_them do
        it { is_expected.to be(expected) }
      end
    end

    context 'when an admin without admin mode views it on GitLab.com', :saas_gitlab_com_subscriptions do
      let(:viewer) { admin }
      let(:container) { project }
      let(:governing_namespace) { nil }

      it { is_expected.to be(false) }
    end

    context 'when a non-admin outside the top-level group views it on GitLab.com', :saas_gitlab_com_subscriptions do
      let(:viewer) { user }

      where(:container, :governing_namespace) do
        ref(:project) | nil
        ref(:project) | ref(:own_duo_namespace)
        ref(:group)   | nil
        ref(:group)   | ref(:own_duo_namespace)
      end

      with_them do
        it { is_expected.to be(false) }
      end
    end

    context 'when there is no current user', :saas_gitlab_com_subscriptions do
      let(:viewer) { nil }
      let(:container) { project }
      let(:governing_namespace) { nil }

      it { is_expected.to be(false) }
    end

    context 'when not on GitLab.com', :enable_admin_mode do
      let(:viewer) { admin }
      let(:container) { project }
      let(:governing_namespace) { nil }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#duo_chat_for' do
    it 'creates separate instances for different containers' do
      expect(::Gitlab::Llm::DuoChat).to receive(:new).twice.and_call_original

      helper.send(:duo_chat_for, project)
      helper.send(:duo_chat_for, group)
    end
  end

  describe '#usage_billing_forbidden?' do
    context 'when container is a Project' do
      it 'returns true when DuoChat billing is forbidden' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:usage_billing_forbidden?).and_return(true)
        end

        expect(helper.send(:usage_billing_forbidden?, project)).to be true
      end

      it 'returns false when DuoChat billing is not forbidden' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:usage_billing_forbidden?).and_return(false)
        end

        expect(helper.send(:usage_billing_forbidden?, project)).to be false
      end
    end

    context 'when container is a Group' do
      it 'returns true when DuoChat billing is forbidden' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:usage_billing_forbidden?).and_return(true)
        end

        expect(helper.send(:usage_billing_forbidden?, group)).to be true
      end

      it 'returns false when DuoChat billing is not forbidden' do
        allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
          allow(instance).to receive(:usage_billing_forbidden?).and_return(false)
        end

        expect(helper.send(:usage_billing_forbidden?, group)).to be false
      end
    end
  end
end
