# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ItemConsumerPolicy, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group, developers: user) }

  shared_examples 'restricts all consumer permissions' do
    it { expect_disallowed(:execute_ai_catalog_item) }
    it { expect_disallowed(:read_ai_catalog_item_consumer) }
    it { expect_disallowed(:admin_ai_catalog_item_consumer) }
  end

  shared_examples 'allows all consumer permissions' do
    it { expect_allowed(:execute_ai_catalog_item) }
    it { expect_allowed(:read_ai_catalog_item_consumer) }
    it { expect_allowed(:admin_ai_catalog_item_consumer) }
  end

  shared_examples 'allows execute and read consumer permissions' do
    it { expect_allowed(:execute_ai_catalog_item) }
    it { expect_allowed(:read_ai_catalog_item_consumer) }
  end

  context 'when item consumer belongs to a project' do
    let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, project: build_stubbed(:project)) }

    subject(:policy) { described_class.new(user, item_consumer) }

    it { is_expected.to delegate_to(::ProjectPolicy) }
  end

  context 'when item consumer belongs to a group' do
    let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, group: build_stubbed(:group)) }

    subject(:policy) { described_class.new(user, item_consumer) }

    it { is_expected.to delegate_to(::GroupPolicy) }
  end

  describe 'when item is a custom flow' do
    let_it_be(:flow_group) { create(:group) }
    let_it_be(:flow_project) { create(:project, group: flow_group, developers: user) }
    let_it_be(:flow_item) { create(:ai_catalog_flow, :with_released_version, project: flow_project) }
    let_it_be_with_reload(:item_consumer) { create(:ai_catalog_item_consumer, project: flow_project, item: flow_item) }

    let(:flows_available) { false }

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(flow_project, flows: flows_available)
    end

    context 'when StageCheck :ai_catalog_flows is false' do
      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when StageCheck :ai_catalog_flows is true' do
      let(:flows_available) { true }

      it_behaves_like 'allows execute and read consumer permissions'
    end

    describe 'when duo_custom_flows_enabled setting is toggled' do
      let(:flows_available) { true }
      let_it_be(:maintainer) { create(:user, maintainer_of: flow_project) }

      subject(:policy) { described_class.new(maintainer, item_consumer) }

      context 'when duo_custom_flows_enabled is true (default)' do
        it_behaves_like 'allows all consumer permissions'
      end

      context 'when duo_custom_flows_enabled is false' do
        before do
          item_consumer.root_ancestor.namespace_settings.update!(duo_custom_flows_enabled: false)
        end

        it_behaves_like 'restricts all consumer permissions'
      end
    end
  end

  describe 'when item is a third party flow' do
    let_it_be(:tp_group) { create(:group) }
    let_it_be(:tp_project) { create(:project, group: tp_group, developers: user) }
    let_it_be(:tp_item) { create(:ai_catalog_third_party_flow, :with_released_version, project: tp_project) }
    let_it_be_with_reload(:item_consumer) { create(:ai_catalog_item_consumer, project: tp_project, item: tp_item) }

    let(:third_party_flows_available) { false }

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(tp_project, third_party_flows: third_party_flows_available)
    end

    context 'when StageCheck :ai_catalog_third_party_flows is false' do
      it { expect_disallowed(:execute_ai_catalog_item) }
    end

    context 'when StageCheck :ai_catalog_third_party_flows is true' do
      let(:third_party_flows_available) { true }

      it_behaves_like 'allows execute and read consumer permissions'
    end

    describe 'when duo_external_agents_enabled setting is toggled' do
      let(:third_party_flows_available) { true }
      let_it_be(:maintainer) { create(:user, maintainer_of: tp_project) }

      subject(:policy) { described_class.new(maintainer, item_consumer) }

      context 'when duo_external_agents_enabled is true (default)' do
        it_behaves_like 'allows all consumer permissions'
      end

      context 'when duo_external_agents_enabled is false' do
        before do
          item_consumer.root_ancestor.namespace_settings.update!(duo_external_agents_enabled: false)
        end

        it_behaves_like 'restricts all consumer permissions'
      end
    end
  end

  describe 'when item is a beta foundational flow' do
    let_it_be(:beta_group, freeze: false) { create(:group) }
    let_it_be(:beta_project) { create(:project, group: beta_group, developers: user) }
    let_it_be(:beta_flow) do
      create(:ai_catalog_flow, :public, :with_released_version, project: beta_project,
        foundational_flow_reference: 'sast_fp_detection/v1')
    end

    let_it_be(:item_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: beta_project, item: beta_flow)
    end

    let_it_be(:beta_flow_enabled) do
      create(:ai_catalog_enabled_foundational_flow, :for_project,
        project: beta_project,
        catalog_item: beta_flow)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      # Stub beta? since no foundational flows are currently in beta.
      # This ensures the beta_foundational_flow condition is exercised.
      allow(::Ai::Catalog::FoundationalFlow).to receive(:beta?).with('sast_fp_detection/v1').and_return(true)
      stub_stage_checks(beta_project, foundational_flows: true)
      # sast_fp_detection is ultimate_only, so an Ultimate license is required for
      # the beta-feature gate to be the only variable under test.
      stub_licensed_features(ai_catalog: true, ai_features: true)
    end

    context 'when beta features are disabled on SaaS', :saas_gitlab_com_subscriptions do
      before do
        beta_group.namespace_settings.update!(experiment_features_enabled: false)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when beta features are enabled on SaaS', :saas_gitlab_com_subscriptions do
      before do
        beta_group.namespace_settings.update!(experiment_features_enabled: true)
      end

      it { expect_allowed(:execute_ai_catalog_item) }
    end

    context 'when beta features are disabled on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_application_setting(instance_level_ai_beta_features_enabled: false)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when beta features are enabled on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_application_setting(instance_level_ai_beta_features_enabled: true)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when item consumer belongs to a group' do
      let_it_be(:group_consumer) do
        create(:ai_catalog_item_consumer, group: beta_group, item: beta_flow)
      end

      subject(:policy) { described_class.new(user, group_consumer) }

      before do
        stub_stage_checks(beta_group, foundational_flows: true)
        stub_saas_features(gitlab_com_subscriptions: true)
        beta_group.namespace_settings.update!(experiment_features_enabled: false)
      end

      it_behaves_like 'restricts all consumer permissions'
    end
  end

  describe 'when item is a GA foundational flow' do
    let_it_be(:ga_group, freeze: false) { create(:group) }
    let_it_be_with_reload(:ga_project) { create(:project, group: ga_group, developers: user) }
    let_it_be(:ga_flow) do
      create(:ai_catalog_flow, :public, :with_released_version, project: ga_project,
        foundational_flow_reference: 'code_review/v1')
    end

    let_it_be(:item_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: ga_project, item: ga_flow)
    end

    let_it_be(:ga_flow_enabled) do
      create(:ai_catalog_enabled_foundational_flow, :for_project,
        project: ga_project,
        catalog_item: ga_flow)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      ga_group.namespace_settings.update!(experiment_features_enabled: true)
      stub_stage_checks(ga_project, foundational_flows: true)
    end

    context 'when beta features are disabled on SaaS', :saas_gitlab_com_subscriptions do
      before do
        ga_group.namespace_settings.update!(experiment_features_enabled: false)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when beta features are disabled on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_application_setting(instance_level_ai_beta_features_enabled: false)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when duo_foundational_flows_enabled is false' do
      before do
        ga_project.update!(duo_foundational_flows_enabled: false)
      end

      it { expect_disallowed(:execute_ai_catalog_item) }
    end

    context 'when StageCheck returns false for foundational_flows' do
      before do
        stub_stage_checks(ga_project, foundational_flows: false)
      end

      it { expect_disallowed(:execute_ai_catalog_item) }
    end

    context 'when flow is not in the allow list' do
      before do
        ga_flow_enabled.destroy!
      end

      it { expect_disallowed(:execute_ai_catalog_item) }
    end
  end

  describe 'when item is an ultimate-only foundational flow' do
    let_it_be(:ultimate_flow) do
      create(:ai_catalog_flow, :public, :with_released_version, project: project,
        foundational_flow_reference: 'resolve_sast_vulnerability/v1')
    end

    let_it_be(:item_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: project, item: ultimate_flow)
    end

    let_it_be(:ultimate_flow_enabled) do
      create(:ai_catalog_enabled_foundational_flow, :for_project,
        project: project,
        catalog_item: ultimate_flow)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(project, foundational_flows: true)
    end

    context 'when namespace does not have an AI license' do
      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when namespace has only a Premium license' do
      before do
        stub_licensed_features(ai_catalog: true, ai_features: false)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when namespace has an Ultimate license' do
      before do
        stub_licensed_features(ai_features: true)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when item consumer belongs to a group without license' do
      let_it_be(:group_consumer) do
        create(:ai_catalog_item_consumer, group: group, item: ultimate_flow)
      end

      subject(:policy) { described_class.new(user, group_consumer) }

      before do
        stub_stage_checks(group, foundational_flows: true)
      end

      it_behaves_like 'restricts all consumer permissions'
    end
  end

  describe 'when item is a non-ultimate foundational flow' do
    let_it_be(:free_flow) do
      create(:ai_catalog_flow, :public, :with_released_version, project: project,
        foundational_flow_reference: 'code_review/v1')
    end

    let_it_be(:item_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: project, item: free_flow)
    end

    let_it_be(:free_flow_enabled) do
      create(:ai_catalog_enabled_foundational_flow, :for_project,
        project: project,
        catalog_item: free_flow)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(project, foundational_flows: true)
      stub_licensed_features(ai_catalog: false)
    end

    it_behaves_like 'allows execute and read consumer permissions'
  end

  describe 'when item is a feature-flag-gated foundational flow' do
    let_it_be(:gated_group, freeze: false) { create(:group) }
    let_it_be(:gated_project) { create(:project, group: gated_group, developers: user) }
    let_it_be(:gated_flow) do
      create(:ai_catalog_flow, :public, :with_released_version, project: gated_project,
        foundational_flow_reference: 'code_review/v1')
    end

    let_it_be(:item_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: gated_project, item: gated_flow)
    end

    let_it_be(:gated_flow_enabled) do
      create(:ai_catalog_enabled_foundational_flow, :for_project,
        project: gated_project,
        catalog_item: gated_flow)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(gated_project, foundational_flows: true)
    end

    context 'when the feature flag is enabled' do
      before do
        allow(::Ai::Catalog::FoundationalFlow.code_review_v1)
          .to receive_messages(blocked_by_settings_for?: false, blocked_for?: false)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when the flow settings block it' do
      let_it_be(:owner) { create(:user, owner_of: gated_project) }

      subject(:policy) { described_class.new(owner, item_consumer) }

      before do
        allow(::Ai::Catalog::FoundationalFlow.code_review_v1)
          .to receive_messages(blocked_by_settings_for?: true, blocked_for?: true)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when only the enablement lookup blocks it' do
      let_it_be(:owner) { create(:user, owner_of: gated_project) }

      subject(:policy) { described_class.new(owner, item_consumer) }

      before do
        allow(::Ai::Catalog::FoundationalFlow.code_review_v1)
          .to receive_messages(blocked_by_settings_for?: false, blocked_for?: true)
      end

      it { expect_allowed(:read_ai_catalog_item_consumer) }
      it { expect_allowed(:admin_ai_catalog_item_consumer) }
      it { expect_disallowed(:execute_ai_catalog_item) }
    end

    context 'when item consumer belongs to a group' do
      let_it_be(:group_consumer) do
        create(:ai_catalog_item_consumer, group: gated_group, item: gated_flow)
      end

      let_it_be(:gated_flow_enabled_for_group) do
        create(:ai_catalog_enabled_foundational_flow, :for_namespace,
          namespace: gated_group,
          catalog_item: gated_flow)
      end

      before_all do
        gated_group.add_developer(user)
      end

      subject(:policy) { described_class.new(user, group_consumer) }

      before do
        stub_stage_checks(gated_group, foundational_flows: true)
      end

      context 'when the feature flag is enabled' do
        before do
          allow(::Ai::Catalog::FoundationalFlow.code_review_v1)
            .to receive_messages(blocked_by_settings_for?: false, blocked_for?: false)
        end

        it { expect_allowed(:read_ai_catalog_item_consumer) }

        # execute_ai_catalog_item is only ever granted via a project-level role (see
        # config/authz/roles/*.yml), so a group-level consumer can never execute
        # regardless of the feature flag state.
        it { expect_disallowed(:execute_ai_catalog_item) }
      end

      context 'when the flow settings block it' do
        let_it_be(:group_owner) { create(:user, owner_of: gated_group) }

        subject(:policy) { described_class.new(group_owner, group_consumer) }

        before do
          allow(::Ai::Catalog::FoundationalFlow.code_review_v1)
            .to receive_messages(blocked_by_settings_for?: true, blocked_for?: true)
        end

        it_behaves_like 'restricts all consumer permissions'
      end

      context 'when only the enablement lookup blocks it' do
        let_it_be(:group_owner) { create(:user, owner_of: gated_group) }

        subject(:policy) { described_class.new(group_owner, group_consumer) }

        before do
          allow(::Ai::Catalog::FoundationalFlow.code_review_v1)
            .to receive_messages(blocked_by_settings_for?: false, blocked_for?: true)
        end

        it { expect_allowed(:read_ai_catalog_item_consumer) }
        it { expect_allowed(:admin_ai_catalog_item_consumer) }
        it { expect_disallowed(:execute_ai_catalog_item) }
      end
    end
  end

  describe 'when item is an ultimate-only foundational chat agent', :saas do
    # Security Analyst has global_catalog_id: 356 and ultimate_only: true
    let_it_be(:agent_catalog_item) do
      create(:ai_catalog_item, :agent, :public, :with_released_version, id: 356, project: project)
    end

    let_it_be(:item_consumer, freeze: false) do
      create(:ai_catalog_item_consumer, project: project, item: agent_catalog_item)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_saas_features(gitlab_duo_saas_only: true)
      stub_stage_checks(project)
    end

    context 'when namespace does not have an AI license' do
      before do
        stub_licensed_features(ai_features: false)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when namespace has only a Premium license' do
      before do
        stub_licensed_features(ai_catalog: true, ai_features: false)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when namespace has an Ultimate license' do
      before do
        stub_licensed_features(ai_features: true)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when no foundational chat agent is found for the catalog item' do
      before do
        allow(::Ai::FoundationalChatAgent).to receive(:for_catalog_item)
          .with(agent_catalog_item.id).and_return(nil)
      end

      it_behaves_like 'allows execute and read consumer permissions'
    end
  end

  context 'when ai_catalog_restricted_to_group_hierarchy is enabled on the top-level group' do
    let_it_be_with_reload(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group, developers: user) }

    let(:item_consumer) do
      build(:ai_catalog_item_consumer, project: project, item: item)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      group.ai_settings.update!(ai_catalog_restricted_to_group_hierarchy: true)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    end

    context 'when item belongs to a project within the same top-level group' do
      let_it_be(:item_project) { create(:project, group: group, developers: user) }
      let_it_be(:item) { create(:ai_catalog_flow, :public, :with_released_version, project: item_project) }

      it_behaves_like 'allows execute and read consumer permissions'
    end

    context 'when item belongs to project outside the top-level group' do
      let_it_be(:item_project) { create(:project, developers: user) }
      let_it_be(:item) { create(:ai_catalog_flow, :public, :with_released_version, project: item_project) }

      it_behaves_like 'restricts all consumer permissions'

      context 'when item is foundational' do
        before do
          allow(item).to receive(:foundational?).and_return(true)
        end

        it_behaves_like 'allows execute and read consumer permissions'
      end
    end
  end

  describe 'when item is a custom agent' do
    let_it_be(:agent_group) { create(:group) }
    let_it_be(:agent_project) { create(:project, group: agent_group, developers: user) }
    let_it_be(:agent_item) { create(:ai_catalog_agent, :with_released_version, project: agent_project) }
    let_it_be_with_reload(:item_consumer) do
      create(:ai_catalog_item_consumer, project: agent_project, item: agent_item)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(agent_project)
    end

    describe 'when duo_custom_agents_enabled setting is toggled' do
      let_it_be(:maintainer) { create(:user, maintainer_of: agent_project) }

      subject(:policy) { described_class.new(maintainer, item_consumer) }

      context 'when duo_custom_agents_enabled is true (default)' do
        it_behaves_like 'allows all consumer permissions'
      end

      context 'when duo_custom_agents_enabled is false' do
        before do
          item_consumer.root_ancestor.namespace_settings.update!(duo_custom_agents_enabled: false)
        end

        it_behaves_like 'restricts all consumer permissions'
      end
    end
  end

  describe 'when item is a software_factory' do
    let_it_be(:item_project) { create(:project, :in_group) }
    let_it_be(:consumer_group) { item_project.group }
    let_it_be(:consumer_project) { create(:project, group: consumer_group) }
    let_it_be(:maintainer) { create(:user, maintainer_of: consumer_project) }
    let_it_be(:factory_item) do
      create(:ai_catalog_software_factory, :restricted, :with_released_version, project: item_project)
    end

    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, project: consumer_project, item: factory_item) }

    let(:current_user) { maintainer }

    subject(:policy) { described_class.new(current_user, item_consumer) }

    before do
      stub_stage_checks(consumer_project)
    end

    context 'when ai_catalog_dap_factories is enabled for the consumer and item projects' do
      before do
        stub_feature_flags(ai_catalog_dap_factories: [consumer_project, item_project])
      end

      it { expect_disallowed(:execute_ai_catalog_item) }
      it { expect_allowed(:read_ai_catalog_item_consumer) }
      it { expect_allowed(:admin_ai_catalog_item_consumer) }
    end

    context 'when ai_catalog_dap_factories is enabled for the item project only' do
      before do
        stub_feature_flags(ai_catalog_dap_factories: item_project)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when ai_catalog_dap_factories is enabled for the consumer project only' do
      before do
        stub_feature_flags(ai_catalog_dap_factories: consumer_project)
      end

      it_behaves_like 'restricts all consumer permissions'
    end

    context 'when ai_catalog_dap_factories is disabled' do
      before do
        stub_feature_flags(ai_catalog_dap_factories: false)
      end

      it_behaves_like 'restricts all consumer permissions'

      context 'when admin', :enable_admin_mode do
        let(:current_user) { create(:admin) }

        it_behaves_like 'restricts all consumer permissions'
      end
    end

    context 'when item consumer belongs to a group' do
      let_it_be(:group_owner) { create(:user, owner_of: consumer_group) }

      let(:current_user) { group_owner }
      let(:item_consumer) { build_stubbed(:ai_catalog_item_consumer, group: consumer_group, item: factory_item) }

      before do
        stub_stage_checks(consumer_group)
      end

      context 'when ai_catalog_dap_factories is enabled for the consumer group and item project' do
        before do
          stub_feature_flags(ai_catalog_dap_factories: [consumer_group, item_project])
        end

        it { expect_allowed(:read_ai_catalog_item_consumer) }
      end

      context 'when ai_catalog_dap_factories is enabled for the item project only' do
        before do
          stub_feature_flags(ai_catalog_dap_factories: item_project)
        end

        it_behaves_like 'restricts all consumer permissions'
      end
    end
  end

  describe 'restricted item visibility' do
    let_it_be(:owner_group) { create(:group) }
    let_it_be(:owner_project) { create(:project, group: owner_group) }
    let_it_be(:restricted_item) do
      create(:ai_catalog_agent, :restricted, :with_released_version, project: owner_project)
    end

    let(:item_consumer) do
      build_stubbed(:ai_catalog_item_consumer, project: consumer_project, item: restricted_item)
    end

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      enable_ai_catalog
    end

    context 'when the consumer is in the same TLG hierarchy as the item' do
      let_it_be(:consumer_project) { create(:project, group: owner_group, maintainers: user) }

      it { expect_allowed(:execute_ai_catalog_item) }
      it { expect_allowed(:read_ai_catalog_item_consumer) }
      it { expect_allowed(:admin_ai_catalog_item_consumer) }
    end

    context 'when the consumer is outside the TLG hierarchy of the item' do
      let_it_be(:other_group) { create(:group) }
      let_it_be(:consumer_project) { create(:project, group: other_group, maintainers: user) }

      it { expect_disallowed(:execute_ai_catalog_item) }
      it { expect_disallowed(:read_ai_catalog_item_consumer) }
      it { expect_disallowed(:admin_ai_catalog_item_consumer) }
      it { expect_disallowed(:read_ai_catalog_item_consumer_variable) }
    end
  end

  describe 'read_ai_catalog_item_consumer_variable' do
    let_it_be(:variable_project) { create(:project, group: group) }
    let_it_be(:maintainer) { create(:user, maintainer_of: variable_project) }
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: variable_project) }

    before do
      enable_ai_catalog
    end

    context 'when the user is a maintainer' do
      subject(:policy) { described_class.new(maintainer, item_consumer) }

      it { expect_allowed(:read_ai_catalog_item_consumer_variable) }

      context 'when the AI catalog is not available' do
        before do
          enable_ai_catalog(false)
        end

        it { expect_disallowed(:read_ai_catalog_item_consumer_variable) }
      end

      context 'when the item is an external agent' do
        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, :for_third_party_flow, project: variable_project)
        end

        it { expect_allowed(:admin_ai_catalog_item_consumer) }
        it { expect_disallowed(:read_ai_catalog_item_consumer_variable) }
      end

      context 'when the flow runs only on GitLab-hosted runners' do
        let_it_be(:hosted_only_item) do
          create(:ai_catalog_flow, :public,
            foundational_flow_reference: ::Ai::Catalog::FoundationalFlow.bl_security_experimental.reference)
        end

        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, project: variable_project, item: hosted_only_item)
        end

        # Open the beta, license and flow-settings gates so only the hosted-runner check can deny.
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
          stub_application_setting(instance_level_ai_beta_features_enabled: true)
          stub_licensed_features(ai_catalog: true, ai_features: true)
          allow(::Ai::Catalog::FoundationalFlow.bl_security_experimental)
            .to receive_messages(blocked_by_settings_for?: false, blocked_for?: false)
        end

        it { expect_allowed(:admin_ai_catalog_item_consumer) }
        it { expect_disallowed(:read_ai_catalog_item_consumer_variable) }
      end
    end

    context 'when the user is an auditor' do
      subject(:policy) { described_class.new(create(:auditor), item_consumer) }

      it { expect_allowed(:read_ai_catalog_item_consumer) }
      it { expect_disallowed(:read_ai_catalog_item_consumer_variable) }
    end
  end

  describe 'update_ai_catalog_item_consumer_variable' do
    let_it_be(:variable_project) { create(:project, group: group) }
    let_it_be(:maintainer) { create(:user, maintainer_of: variable_project) }
    let_it_be(:developer) { create(:user, developer_of: variable_project) }
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, :for_flow, project: variable_project) }

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      enable_ai_catalog
    end

    context 'when the user is a maintainer' do
      let(:user) { maintainer }

      it { expect_allowed(:update_ai_catalog_item_consumer_variable) }

      context 'when the AI catalog is not available' do
        before do
          enable_ai_catalog(false)
        end

        it { expect_disallowed(:update_ai_catalog_item_consumer_variable) }
      end

      context 'when the item is an external agent' do
        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, :for_third_party_flow, project: variable_project)
        end

        it { expect_allowed(:admin_ai_catalog_item_consumer) }
        it { expect_disallowed(:update_ai_catalog_item_consumer_variable) }
      end

      context 'when the flow runs only on GitLab-hosted runners' do
        let_it_be(:hosted_only_item) do
          create(:ai_catalog_flow, :public,
            foundational_flow_reference: ::Ai::Catalog::FoundationalFlow.bl_security_experimental.reference)
        end

        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, project: variable_project, item: hosted_only_item)
        end

        # Open the beta, license and flow-settings gates so only the hosted-runner check can deny.
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
          stub_application_setting(instance_level_ai_beta_features_enabled: true)
          stub_licensed_features(ai_catalog: true, ai_features: true)
          allow(::Ai::Catalog::FoundationalFlow.bl_security_experimental)
            .to receive_messages(blocked_by_settings_for?: false, blocked_for?: false)
        end

        it { expect_allowed(:admin_ai_catalog_item_consumer) }
        it { expect_disallowed(:update_ai_catalog_item_consumer_variable) }
      end

      context 'when the item is a software factory' do
        let_it_be(:factory_project) { create(:project, group: group) }
        let_it_be(:factory_item) do
          create(:ai_catalog_software_factory, :restricted, :with_released_version, project: factory_project)
        end

        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, project: variable_project, item: factory_item)
        end

        it { expect_allowed(:admin_ai_catalog_item_consumer) }
        it { expect_disallowed(:update_ai_catalog_item_consumer_variable) }
      end

      context 'when the item is a beta foundational flow' do
        let_it_be(:beta_flow) do
          create(:ai_catalog_flow, :public, :with_released_version, project: variable_project,
            foundational_flow_reference: 'sast_fp_detection/v1')
        end

        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, project: variable_project, item: beta_flow)
        end

        before do
          allow(::Ai::Catalog::FoundationalFlow).to receive(:beta?).with('sast_fp_detection/v1').and_return(true)
          stub_saas_features(gitlab_com_subscriptions: false)
          stub_licensed_features(ai_catalog: true, ai_features: true)
        end

        context 'when beta features are disabled' do
          before do
            stub_application_setting(instance_level_ai_beta_features_enabled: false)
          end

          it { expect_disallowed(:update_ai_catalog_item_consumer_variable) }
        end

        context 'when beta features are enabled' do
          before do
            stub_application_setting(instance_level_ai_beta_features_enabled: true)
          end

          it { expect_allowed(:update_ai_catalog_item_consumer_variable) }
        end
      end
    end

    context 'when the user is a developer' do
      let(:user) { developer }

      it { expect_disallowed(:update_ai_catalog_item_consumer_variable) }
    end
  end

  describe 'when pinned version is not executable' do
    let_it_be(:pin_group) { create(:group) }
    let_it_be(:pin_project) { create(:project, group: pin_group, developers: user) }
    let_it_be(:pin_item, freeze: false) { create(:ai_catalog_flow, :with_released_version, project: pin_project) }
    let_it_be(:item_consumer, freeze: false) { create(:ai_catalog_item_consumer, project: pin_project, item: pin_item) }

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_stage_checks(pin_project, flows: true)
    end

    after do
      item_consumer.update!(pinned_version_prefix: nil)
      item_consumer.instance_variable_set(:@pinned_version, nil)
    end

    context 'when pinned_version cannot be resolved' do
      before do
        item_consumer.instance_variable_set(:@pinned_version, nil)
        item_consumer.update!(pinned_version_prefix: "99.99.99")
        allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it { expect_disallowed(:execute_ai_catalog_item) }
    end

    context 'when pinned_version is in draft state' do
      let(:item_version) do
        create(:ai_catalog_flow_version, :draft, item: pin_item)
      end

      before do
        item_consumer.instance_variable_set(:@pinned_version, nil)
        item_consumer.update!(pinned_version_prefix: item_version.version)
      end

      it { expect_disallowed(:execute_ai_catalog_item) }
    end
  end

  describe 'when the catalog license is off' do
    let_it_be(:license_project) { create(:project, maintainers: user) }
    let_it_be(:license_item) { create(:ai_catalog_flow, :with_released_version, project: license_project) }
    let_it_be(:item_consumer) { create(:ai_catalog_item_consumer, project: license_project, item: license_item) }

    subject(:policy) { described_class.new(user, item_consumer) }

    before do
      stub_licensed_features(ai_catalog: false, ai_workflows: false, ai_features: true)
    end

    it_behaves_like 'restricts all consumer permissions'

    # The settings checks are costly, so the failing enable rules must decide first.
    it 'does not run the settings checks' do
      expect(item_consumer).not_to receive(:blocked_by_settings_for?)

      policy.allowed?(:execute_ai_catalog_item)
      policy.allowed?(:read_ai_catalog_item_consumer)
      policy.allowed?(:admin_ai_catalog_item_consumer)
    end
  end
end
