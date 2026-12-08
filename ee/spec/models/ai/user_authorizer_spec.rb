# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::UserAuthorizer, feature_category: :ai_abstraction_layer do
  describe '.clear_group_with_ai_available_cache', :use_clean_rails_redis_caching do
    let_it_be(:user) { create(:user) }
    let_it_be(:other_user) { create(:user) }
    let_it_be(:yet_another_user) { create(:user) }
    let_it_be(:billable_groups_user) { create(:user) }

    before do
      stub_saas_features(gitlab_com_subscriptions: true)

      Rails.cache.write(['users', user.id, described_class::GROUP_WITH_AI_ENABLED_CACHE_KEY], false)
      Rails.cache.write(['users', other_user.id, described_class::GROUP_WITH_AI_ENABLED_CACHE_KEY], false)

      described_class.new(billable_groups_user).gitlab_com_root_group_ids
    end

    it 'clears cache from users with the given ids', :aggregate_failures do
      expect(Rails.cache.fetch(['users', user.id, 'group_with_ai_enabled'])).to be(false)
      expect(Rails.cache.fetch(['users', other_user.id, 'group_with_ai_enabled'])).to be(false)
      expect(Rails.cache.fetch(['users', billable_groups_user.id,
        described_class::ROOT_GROUP_IDS_CACHE_KEY])).to eq([])

      described_class.clear_group_with_ai_available_cache([user.id, yet_another_user.id, billable_groups_user.id])

      expect(Rails.cache.fetch(['users', user.id, 'group_with_ai_enabled'])).to be_nil
      expect(Rails.cache.fetch(['users', other_user.id, 'group_with_ai_enabled'])).to be(false)
      expect(Rails.cache.fetch(['users', billable_groups_user.id,
        described_class::ROOT_GROUP_IDS_CACHE_KEY])).to be_nil
    end

    it 'clears cache when given a single id', :aggregate_failures do
      expect(Rails.cache.fetch(['users', user.id, 'group_with_ai_enabled'])).to be(false)

      described_class.clear_group_with_ai_available_cache(user.id)

      expect(Rails.cache.fetch(['users', user.id, 'group_with_ai_enabled'])).to be_nil
    end

    it 'does not clear the MCP server cache key' do
      cache_key = ['users', user.id, described_class::GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY]
      Rails.cache.write(cache_key, true)

      described_class.clear_group_with_ai_available_cache(user.id)

      expect(Rails.cache.fetch(cache_key)).to be(true)
    end
  end

  describe '.clear_group_with_mcp_server_enabled_cache', :use_clean_rails_redis_caching do
    let_it_be(:user) { create(:user) }
    let_it_be(:other_user) { create(:user) }

    let(:user_cache_key) { ['users', user.id, described_class::GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY] }
    let(:other_user_cache_key) do
      ['users', other_user.id, described_class::GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY]
    end

    before do
      Rails.cache.write(user_cache_key, true)
      Rails.cache.write(other_user_cache_key, true)
    end

    it 'clears the MCP cache only for the given ids', :aggregate_failures do
      described_class.clear_group_with_mcp_server_enabled_cache([user.id])

      expect(Rails.cache.fetch(user_cache_key)).to be_nil
      expect(Rails.cache.fetch(other_user_cache_key)).to be(true)
    end

    it 'accepts a single id' do
      described_class.clear_group_with_mcp_server_enabled_cache(user.id)

      expect(Rails.cache.fetch(user_cache_key)).to be_nil
    end

    it 'clears the root group ids cache only for the given ids', :aggregate_failures do
      user_root_groups_cache_key = ['users', user.id, described_class::ROOT_GROUP_IDS_CACHE_KEY]
      other_user_root_groups_cache_key = ['users', other_user.id, described_class::ROOT_GROUP_IDS_CACHE_KEY]
      Rails.cache.write(user_root_groups_cache_key, [1])
      Rails.cache.write(other_user_root_groups_cache_key, [2])

      described_class.clear_group_with_mcp_server_enabled_cache([user.id])

      expect(Rails.cache.fetch(user_root_groups_cache_key)).to be_nil
      expect(Rails.cache.fetch(other_user_root_groups_cache_key)).to eq([2])
    end

    it 'clears root group ids without clearing the AI enabled cache key', :aggregate_failures do
      ai_cache_key = ['users', user.id, described_class::GROUP_WITH_AI_ENABLED_CACHE_KEY]
      root_groups_cache_key = ['users', user.id, described_class::ROOT_GROUP_IDS_CACHE_KEY]
      Rails.cache.write(ai_cache_key, true)
      Rails.cache.write(root_groups_cache_key, [1])

      described_class.clear_group_with_mcp_server_enabled_cache(user.id)

      expect(Rails.cache.fetch(ai_cache_key)).to be(true)
      expect(Rails.cache.fetch(root_groups_cache_key)).to be_nil
    end
  end

  describe '.duo_pro_cache_key_formatted' do
    it 'formats the cache key correctly' do
      formatted_cache_key = described_class.duo_pro_cache_key_formatted(123)
      expected_cache_key = 'user-123-code-suggestions-add-on-cache'

      expect(formatted_cache_key).to eq(expected_cache_key)
    end
  end

  describe '.for' do
    let_it_be(:user) { create(:user) }
    let_it_be(:other_user) { create(:user) }

    context 'with a request store', :request_store do
      it 'returns the same instance for the same user' do
        authorizer = described_class.for(user)

        expect(described_class.for(user)).to equal(authorizer)
      end

      it 'returns different instances for different users' do
        authorizer = described_class.for(user)

        expect(described_class.for(other_user)).not_to equal(authorizer)
      end
    end

    context 'without a request store' do
      it 'returns a new instance on each call' do
        authorizer = described_class.for(user)

        expect(described_class.for(user)).not_to equal(authorizer)
      end
    end

    context 'when the user has no id' do
      let(:user) { build(:user) }

      it 'returns a new instance on each call', :request_store do
        authorizer = described_class.for(user)

        expect(described_class.for(user)).not_to equal(authorizer)
      end
    end

    context 'when the user is nil' do
      it 'returns a new instance', :request_store do
        expect(described_class.for(nil)).to be_a(described_class)
      end
    end
  end

  describe '#allowed_by_namespace_ids', :saas do
    let_it_be(:user) { create(:user) }
    let_it_be(:add_on_purchase) { create(:gitlab_subscription_add_on_purchase) }

    subject(:namespace_ids) do
      described_class.new(user).allowed_by_namespace_ids(:chat, unit_primitive_name: :duo_classic_chat)
    end

    context 'when the user has no Duo seat' do
      it { is_expected.to eq([]) }
    end

    context 'when the user has an active Duo seat' do
      before do
        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: add_on_purchase)
      end

      it { is_expected.to eq([add_on_purchase.namespace_id]) }
    end
  end

  describe '#allowed_to_use?' do
    let(:user) { build_stubbed(:user) }
    let(:group) { build_stubbed(:group) }

    let(:response) do
      ::Ai::UserAuthorizable::Response.new(
        allowed?: allowed, namespace_ids: [], enablement_type: nil, authorized_by_duo_core: false
      )
    end

    subject do
      described_class.new(user).allowed_to_use?(
        :chat, unit_primitive_name: :duo_chat, licensed_feature: :ai_features, root_namespace: group
      )
    end

    before do
      allow(user).to receive(:allowed_to_use)
        .with(:chat, unit_primitive_name: :duo_chat, licensed_feature: :ai_features, root_namespace: group)
        .and_return(response)
    end

    context 'when the response allows the feature' do
      let(:allowed) { true }

      it { is_expected.to be(true) }
    end

    context 'when the response denies the feature' do
      let(:allowed) { false }

      it { is_expected.to be(false) }
    end
  end

  describe '#allowed_to_use_for_resource?' do
    let_it_be_with_refind(:user) { create(:user) }
    let_it_be(:group) { create(:group) }
    let_it_be(:resource) { create(:project, group: group) }

    let(:allowed_by_namespace_ids) { [group.id] }

    let(:allowed_response) do
      ::Ai::UserAuthorizable::Response.new(
        allowed?: true,
        namespace_ids: allowed_by_namespace_ids,
        enablement_type: 'duo_pro',
        authorized_by_duo_core: false
      )
    end

    let(:denied_response) do
      ::Ai::UserAuthorizable::Response.new(
        allowed?: false,
        namespace_ids: [],
        enablement_type: nil,
        authorized_by_duo_core: false
      )
    end

    before do
      allow(user).to receive(:allowed_to_use).and_return(allowed_response)
    end

    subject { described_class.new(user).allowed_to_use_for_resource?(:my_feature, resource: resource) }

    context 'when on Gitlab.com instance', :saas do
      shared_examples 'checking for fallback namespace' do
        let(:fallback_namespace) { build(:group) }

        context 'when user has duo_default_namespace' do
          before do
            allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(fallback_namespace)
          end

          it { is_expected.to be(true) }
        end

        context 'when user does not have duo_default_namespace' do
          it { is_expected.to be(false) }
        end
      end

      context 'when allowed_to_use returns allowed' do
        context 'when resource responds to root_ancestor' do
          context 'when resource root_ancestor is in allowed namespace_ids' do
            before do
              allow(allowed_response).to receive(:namespace_ids).and_return([group.id])
            end

            it { is_expected.to be(true) }
          end

          context 'when resource root_ancestor is not in allowed namespace_ids' do
            let(:allowed_by_namespace_ids) { [999] }

            it_behaves_like 'checking for fallback namespace'
          end
        end

        context 'when resource does not respond to root_ancestor' do
          let(:resource) { build(:user) }

          it_behaves_like 'checking for fallback namespace'
        end
      end

      context 'when allowed_to_use returns denied' do
        before do
          allow(user).to receive(:allowed_to_use).and_return(denied_response)
        end

        it { is_expected.to be(false) }
      end

      context 'when user has both Duo Core and Duo Pro subscriptions' do
        let_it_be(:duo_core_add_on) { create(:gitlab_subscription_add_on, :duo_core) }
        let_it_be(:duo_pro_add_on) { create(:gitlab_subscription_add_on, :duo_pro) }

        let_it_be_with_refind(:duo_core_purchase) do
          create(:gitlab_subscription_add_on_purchase, add_on: duo_core_add_on)
        end

        let_it_be_with_refind(:duo_pro_purchase) do
          create(:gitlab_subscription_add_on_purchase, add_on: duo_pro_add_on)
        end

        let(:resource) { duo_core_purchase.namespace }

        subject(:result) { described_class.new(user).allowed_to_use_for_resource?(:duo_chat, resource: resource) }

        before do
          allow(user).to receive(:allowed_to_use).and_call_original

          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: duo_pro_purchase
          )
          [duo_core_purchase.namespace, duo_pro_purchase.namespace].each do |namespace|
            namespace.add_guest(user)
            namespace.namespace_settings.update!(duo_core_features_enabled: true)
          end
        end

        it 'returns true' do
          expect(result).to be(true)
        end
      end
    end

    context 'when on Self managed instance' do
      context 'when allowed_to_use returns allowed' do
        it { is_expected.to be(true) }
      end

      context 'when allowed_to_use returns denied' do
        before do
          allow(user).to receive(:allowed_to_use).and_return(denied_response)
        end

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#allowed_to_use_through_namespace?' do
    let_it_be(:user) { create(:user) }

    subject(:is_allowed) { described_class.new(user).allowed_to_use_through_namespace?(:duo_agent_platform) }

    context 'when no access rules exist' do
      it { is_expected.to be true }
    end

    context 'when a rule allows the user' do
      before do
        create(:ai_instance_accessible_entity_rules, :duo_agent_platform, :default_rule)
      end

      it { is_expected.to be true }
    end

    context 'when the rules do not allow the user' do
      before do
        create(:ai_instance_accessible_entity_rules, :duo_agent_platform)
      end

      it { is_expected.to be false }
    end
  end

  describe '#any_group_with_mcp_server_enabled?', :saas, :use_clean_rails_redis_caching do
    let_it_be(:user) { create(:user) }

    subject(:group_with_mcp_server_enabled) { described_class.new(user).any_group_with_mcp_server_enabled? }

    context 'when user is not member of any group' do
      it { is_expected.to be(false) }
    end

    context 'when the user is a member of a group' do
      let_it_be(:user, freeze: false) { create(:user) }
      let_it_be(:group, freeze: false) { create(:group) }

      before_all do
        group.add_developer(user)
      end

      before do
        allow(user).to receive(:authorized_root_ancestor_ids).and_return([group.id])
      end

      context 'when group has mcp_server_enabled = true' do
        before do
          allow(Group).to receive(:with_mcp_server_enabled).and_return(
            Group.where(id: group.id)
          )
        end

        it 'returns true' do
          expect(described_class.new(user).any_group_with_mcp_server_enabled?).to be true
        end

        it 'caches the result with the MCP server cache key' do
          described_class.new(user).any_group_with_mcp_server_enabled?

          expect(
            Rails.cache.fetch(['users', user.id, described_class::GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY])
          ).to be true
        end
      end

      context 'when group has mcp_server_enabled = false' do
        before do
          allow(Group).to receive(:with_mcp_server_enabled).and_return(Group.none)
        end

        it 'returns false' do
          expect(described_class.new(user).any_group_with_mcp_server_enabled?).to be false
        end
      end

      it 'uses the expected cache key' do
        expect(described_class::GROUP_WITH_MCP_SERVER_ENABLED_CACHE_KEY).to eq('group_with_mcp_server_enabled')
      end

      it 'uses the expected cache period' do
        expect(described_class::GROUP_WITH_MCP_SERVER_ENABLED_CACHE_PERIOD).to eq(1.hour)
      end
    end
  end

  describe '#eligible_for_self_managed_gitlab_duo_pro?' do
    using RSpec::Parameterized::TableSyntax

    let_it_be(:active_user) { create(:user) }
    let_it_be(:bot) { create(:user, :bot) }
    let_it_be(:ghost) { create(:user, :ghost) }
    let_it_be(:blocked_user) { create(:user, :blocked) }
    let_it_be(:banned_user) { create(:user, :banned) }
    let_it_be(:pending_approval_user) { create(:user, :blocked_pending_approval) }
    let_it_be(:group) { create(:group) }
    let_it_be(:guest_user) { create(:group_member, :guest, source: group).user }

    subject { described_class.new(user).eligible_for_self_managed_gitlab_duo_pro? }

    context 'when on gitlab.com', :saas_gitlab_com_subscriptions do
      let(:user) { active_user }

      it { is_expected.to be(false) }
    end

    context 'when on self managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      # True for human users, excluding bots, blocked, banned, and pending_approval users.
      where(:user, :result) do
        ref(:bot)                     | false
        ref(:ghost)                   | false
        ref(:blocked_user)            | false
        ref(:banned_user)             | false
        ref(:pending_approval_user)   | false
        ref(:active_user)             | true
        ref(:guest_user)              | true
      end

      with_them do
        it { is_expected.to eq(result) }
      end
    end
  end

  describe '#foundational_agent_available?' do
    let_it_be(:user) { create(:user) }
    let_it_be(:organization) { create(:organization) }
    let(:container) { organization }
    let(:authorizer) { described_class.new(user) }

    context 'without a scope (global check)' do
      before do
        allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, :global).and_return(agentic_allowed)
        allow(authorizer).to receive(:duo_foundational_agents_container).with(nil).and_return(container)

        if container
          allow(container).to receive(:foundational_agent_enabled?).with('some_agent').and_return(agent_enabled)
        end
      end

      subject { authorizer.foundational_agent_available?('some_agent') }

      context 'when agentic mode is available and the agent is enabled' do
        let(:agentic_allowed) { true }
        let(:agent_enabled) { true }

        it { is_expected.to be(true) }
      end

      context 'when agentic mode is not available' do
        let(:agentic_allowed) { false }
        let(:agent_enabled) { true }

        it { is_expected.to be(false) }
      end

      context 'when the agent is disabled' do
        let(:agentic_allowed) { true }
        let(:agent_enabled) { false }

        it { is_expected.to be(false) }
      end

      context 'when there is no governing namespace (SaaS user without Duo)' do
        let(:container) { nil }
        let(:agentic_allowed) { true }

        it { is_expected.to be(false) }
      end
    end

    context 'with a scope' do
      let_it_be(:group) { create(:group) }

      before do
        allow(Ability).to receive(:allowed?).with(user, :access_duo_agentic_chat, group).and_return(agentic_allowed)
        allow(authorizer).to receive(:duo_foundational_agents_container).with(group).and_return(container)
        allow(container).to receive(:foundational_agent_enabled?).with('some_agent').and_return(agent_enabled)
      end

      subject { authorizer.foundational_agent_available?('some_agent', group) }

      context 'when agentic mode is available and the agent is enabled' do
        let(:agentic_allowed) { true }
        let(:agent_enabled) { true }

        it { is_expected.to be(true) }
      end

      context 'when agentic mode is not available for the scope' do
        let(:agentic_allowed) { false }
        let(:agent_enabled) { true }

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#get_self_hosted_feature_setting' do
    let(:user) { build_stubbed(:user) }

    subject(:result) { described_class.new(user).send(:get_self_hosted_feature_setting, unit_primitive_name) }

    context 'when on SaaS', :saas do
      let(:unit_primitive_name) { :code_generations }

      it 'returns nil' do
        expect(result).to be_nil
      end
    end

    context 'when on self-managed' do
      let(:unit_primitive_name) { :code_generations }

      it 'delegates to FeatureSetting.feature_for_unit_primitive' do
        expect(::Ai::FeatureSetting).to receive(:feature_for_unit_primitive).with(:code_generations)
        result
      end
    end
  end

  describe '#get_unit_primitive_model', :aggregate_failures do
    let(:user) { build_stubbed(:user) }
    let(:feature_setting) { nil }
    let(:unit_primitive_class) { Gitlab::CloudConnector::DataModel::UnitPrimitive }
    let(:unit_primitive) { instance_double(Gitlab::CloudConnector::DataModel::UnitPrimitive) }

    subject(:result) do
      described_class.new(user).send(:get_unit_primitive_model, :code_generations, feature_setting: feature_setting)
    end

    before do
      allow(unit_primitive_class).to receive(:find_by_name).and_return(unit_primitive)
    end

    context 'when the static catalog is available' do
      let(:feature_setting) { build_stubbed(:ai_feature_setting, provider: :self_hosted) }

      before do
        stub_saas_features(cloud_connector_static_catalog: true)
      end

      it 'looks up the requested unit primitive even for a self-hosted feature setting' do
        expect(result).to eq(unit_primitive)
        expect(unit_primitive_class).to have_received(:find_by_name).with(:code_generations)
      end
    end

    context 'when the feature setting is self-hosted' do
      let(:feature_setting) { build_stubbed(:ai_feature_setting, provider: :self_hosted) }

      it 'looks up the self_hosted_models unit primitive' do
        expect(result).to eq(unit_primitive)
        expect(unit_primitive_class).to have_received(:find_by_name).with(:self_hosted_models)
      end
    end

    context 'when the feature setting is not given and the lookup finds a self-hosted one' do
      before do
        allow(::Ai::FeatureSetting).to receive(:feature_for_unit_primitive)
          .with(:code_generations).and_return(build_stubbed(:ai_feature_setting, provider: :self_hosted))
      end

      it 'looks up the feature setting for the unit primitive' do
        expect(result).to eq(unit_primitive)
        expect(unit_primitive_class).to have_received(:find_by_name).with(:self_hosted_models)
      end
    end

    context 'when no feature setting exists' do
      it 'looks up the requested unit primitive' do
        expect(result).to eq(unit_primitive)
        expect(unit_primitive_class).to have_received(:find_by_name).with(:code_generations)
      end
    end
  end

  describe '#gitlab_com_root_group_ids', :use_clean_rails_redis_caching do
    using RSpec::Parameterized::TableSyntax

    let_it_be_with_refind(:user) { create(:user) }
    let_it_be(:root_group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: root_group) }
    let_it_be(:group_project) { create(:project, group: root_group) }
    let_it_be(:sub_group_project) { create(:project, group: sub_group) }

    subject { described_class.new(user).gitlab_com_root_group_ids }

    context 'when on gitlab.com', :saas_gitlab_com_subscriptions do
      shared_examples 'excludes root group ids for banned user' do
        context 'when the user is banned' do
          let(:result) { [] }

          before do
            create(:namespace_ban, namespace: root_group, user: user)
          end

          it { is_expected.to eq(result) }
        end
      end

      where(:access_level, :include_group) do
        :guest      | true
        :reporter   | true
        :developer  | true
        :maintainer | true
        :owner      | true
      end

      with_them do
        let(:result) { include_group ? [root_group.id] : [] }

        context 'when the user is a member of the top level group' do
          before do
            root_group.add_member(user, access_level)
          end

          it { is_expected.to eq(result) }

          it 'caches the result' do
            described_class.new(user).gitlab_com_root_group_ids

            expect(
              Rails.cache.fetch(['users', user.id, described_class::ROOT_GROUP_IDS_CACHE_KEY])
            ).to eq(result)
          end
        end

        context 'when the user is a member of a sub group of the top level group' do
          before do
            sub_group.add_member(user, access_level)
          end

          it { is_expected.to eq(result) }

          it_behaves_like 'excludes root group ids for banned user'
        end

        context 'when the user is a member of a project within the top level group' do
          before do
            group_project.add_member(user, access_level)
          end

          it { is_expected.to eq(result) }

          it_behaves_like 'excludes root group ids for banned user'
        end

        context 'when the user is a member of a project within a sub group of the top level group' do
          before do
            sub_group_project.add_member(user, access_level)
          end

          it { is_expected.to eq(result) }

          it_behaves_like 'excludes root group ids for banned user'
        end
      end
    end

    context 'when on self managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it { is_expected.to be_nil }
    end
  end

  describe '#groups_with_duo_core_enabled' do
    let_it_be(:group_with_duo_core) do
      create(:group).tap { |g| g.namespace_settings.update!(duo_core_features_enabled: true) }
    end

    let_it_be(:non_member_group_with_duo_core) do
      create(:group).tap { |g| g.namespace_settings.update!(duo_core_features_enabled: true) }
    end

    let_it_be(:group_without_duo_core) { create(:group) }
    let_it_be(:user) { create(:user, developer_of: [group_with_duo_core, group_without_duo_core]) }

    subject(:groups) { described_class.new(user).groups_with_duo_core_enabled }

    context 'when on gitlab.com', :saas_gitlab_com_subscriptions do
      it 'returns the member groups with Duo Core enabled and skips groups the user is not a member of' do
        expect(groups).to contain_exactly(group_with_duo_core)
      end
    end

    context 'when on self managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it { is_expected.to be_empty }
    end
  end

  describe '#gitlab_credits_purchases' do
    let_it_be(:user) { create(:user) }
    let_it_be(:group) { create(:group, developers: user) }

    subject(:purchases) { described_class.new(user).gitlab_credits_purchases }

    context 'when on gitlab.com', :saas_gitlab_com_subscriptions do
      let_it_be(:add_on) { create(:gitlab_subscription_add_on, :gitlab_credits) }
      let_it_be(:purchase) { create(:gitlab_subscription_add_on_purchase, :active, add_on: add_on, namespace: group) }

      before_all do
        create(:gitlab_subscription_add_on_purchase, :active, add_on: add_on, namespace: create(:group))
      end

      it 'returns the active purchases of the root groups the user belongs to' do
        expect(purchases).to contain_exactly(purchase)
      end
    end

    context 'when on self managed' do
      let_it_be(:purchase) { create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: nil) }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'returns the active instance purchases' do
        expect(purchases).to contain_exactly(purchase)
      end
    end
  end

  describe '#governing_namespace' do
    let_it_be_with_refind(:user) { create(:user) }
    let(:authorizer) { described_class.new(user) }
    let_it_be_with_refind(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:project) { create(:project, group: subgroup) }
    let_it_be(:default_namespace) { create(:group) }

    before do
      allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(default_namespace)
    end

    context 'when scope is nil' do
      it 'returns the default duo namespace' do
        expect(authorizer.governing_namespace).to eq(default_namespace)
      end

      context 'when ApplicationContext has a root namespace' do
        before_all do
          root_group.add_developer(user)
        end

        it 'returns the context root namespace when user is a member' do
          Gitlab::ApplicationContext.with_context(namespace: subgroup) do
            expect(authorizer.governing_namespace).to eq(root_group)
          end
        end

        it 'prefers the context root namespace over the context project' do
          other_group = create(:group, developers: user)

          Gitlab::ApplicationContext.with_raw_context(
            root_namespace: other_group.full_path, project: project.full_path
          ) do
            expect(authorizer.governing_namespace).to eq(other_group)
          end
        end

        it 'returns the default duo namespace when user is not a member of the context root namespace' do
          other_group = create(:group)

          Gitlab::ApplicationContext.with_context(namespace: other_group) do
            expect(authorizer.governing_namespace).to eq(default_namespace)
          end
        end

        it 'returns the default duo namespace when the context root namespace does not exist' do
          Gitlab::ApplicationContext.with_raw_context(root_namespace: 'non/existent/group') do
            expect(authorizer.governing_namespace).to eq(default_namespace)
          end
        end
      end

      context 'when ApplicationContext has a project' do
        before_all do
          root_group.add_developer(user)
        end

        it 'returns the root namespace of the context project when user is a member' do
          Gitlab::ApplicationContext.with_raw_context(project: project.full_path) do
            expect(authorizer.governing_namespace).to eq(root_group)
          end
        end

        it 'returns the default duo namespace when user is not a member of the context project namespace' do
          other_project = create(:project, group: create(:group))

          Gitlab::ApplicationContext.with_raw_context(project: other_project.full_path) do
            expect(authorizer.governing_namespace).to eq(default_namespace)
          end
        end

        it 'returns the default duo namespace when the context project does not exist' do
          Gitlab::ApplicationContext.with_raw_context(project: 'non/existent/project') do
            expect(authorizer.governing_namespace).to eq(default_namespace)
          end
        end
      end
    end

    context 'when scope is a UserNamespace' do
      it 'returns the default duo namespace' do
        expect(authorizer.governing_namespace(create(:namespace))).to eq(default_namespace)
      end
    end

    context 'when scope is provided', :saas_gitlab_com_subscriptions do
      subject { authorizer.governing_namespace(project) }

      let_it_be(:root_group_purchase) { create(:gitlab_subscription_add_on_purchase, namespace: root_group) }

      context 'when user is a member of the root namespace' do
        before_all do
          root_group.add_developer(user)
        end

        it { is_expected.to eq(root_group) }

        it 'returns the root namespace when scope is a subgroup' do
          expect(authorizer.governing_namespace(subgroup)).to eq(root_group)
        end

        it 'returns the root namespace when scope is the root group itself' do
          expect(authorizer.governing_namespace(root_group)).to eq(root_group)
        end
      end

      context 'when user is a member of a subgroup that has no projects' do
        let_it_be(:empty_subgroup) { create(:group, parent: root_group) }

        before_all do
          empty_subgroup.add_developer(user)
        end

        it 'returns the root namespace of the scope' do
          expect(authorizer.governing_namespace(empty_subgroup)).to eq(root_group)
        end
      end

      context 'when user is banned from the root namespace' do
        before_all do
          root_group.add_developer(user)
          create(:namespace_ban, user: user, namespace: root_group)
        end

        it { is_expected.to eq(default_namespace) }
      end

      context 'when user is an indirect member of the root namespace' do
        shared_examples 'attributes by Duo seat' do
          it { is_expected.to eq(default_namespace) }

          context 'with a Duo seat in the root namespace' do
            before_all do
              create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: root_group_purchase)
            end

            it { is_expected.to eq(root_group) }
          end
        end

        context 'when a group of the user is invited to the root namespace' do
          before_all do
            invited_group = create(:group)
            invited_group.add_guest(user)
            create(:group_group_link, :guest, shared_group: root_group, shared_with_group: invited_group)
          end

          it_behaves_like 'attributes by Duo seat'
        end

        context 'when a group of the user is invited to the project' do
          before_all do
            invited_group = create(:group)
            invited_group.add_guest(user)
            create(:project_group_link, project: project, group: invited_group)
          end

          it_behaves_like 'attributes by Duo seat'

          context 'when the project namespace locks group sharing' do
            before_all do
              ::Group.find(subgroup.id).update!(share_with_group_lock: true)
              AuthorizedProjectUpdate::ProjectRecalculateService.new(Project.find(project.id)).execute
              create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: root_group_purchase)
            end

            it { is_expected.to eq(default_namespace) }
          end
        end

        context 'when a subgroup of a group of the user is invited to the project' do
          before_all do
            parent_group = create(:group)
            parent_group.add_guest(user)
            create(:project_group_link, project: project, group: create(:group, parent: parent_group))
            create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: root_group_purchase)
          end

          it 'resolves inherited membership of the invited group' do
            is_expected.to eq(root_group)
          end
        end

        context 'as a direct member of the project' do
          before_all do
            project.add_developer(user)
          end

          it_behaves_like 'attributes by Duo seat'

          context 'with Duo Core enabled in the root namespace' do
            before do
              root_group.namespace_settings.update!(duo_core_features_enabled: true)
            end

            context 'with an active Duo Core purchase' do
              before_all do
                create(:gitlab_subscription_add_on_purchase, :duo_core, :active, namespace: root_group)
              end

              it { is_expected.to eq(root_group) }
            end

            context 'with an expired Duo Core purchase' do
              before_all do
                create(:gitlab_subscription_add_on_purchase, :duo_core, :expired, namespace: root_group)
              end

              it { is_expected.to eq(default_namespace) }
            end
          end

          context 'with GitLab Credits purchased in the root namespace' do
            before_all do
              create(:gitlab_subscription_add_on_purchase, :gitlab_credits, namespace: root_group)
            end

            it { is_expected.to eq(root_group) }
          end
        end

        context 'as an awaiting member of the root namespace' do
          before_all do
            create(:group_member, :developer, :awaiting, source: root_group, user: user)
          end

          it_behaves_like 'attributes by Duo seat'
        end

        context 'with minimal access to the root namespace', :saas do
          before_all do
            create(:group_member, :minimal_access, source: root_group, user: user)
            create(:gitlab_subscription, :premium, namespace: root_group)
          end

          before do
            stub_licensed_features(minimal_access_role: true)
          end

          it_behaves_like 'attributes by Duo seat'
        end
      end

      context 'when user is not a member of the root namespace' do
        it { is_expected.to eq(default_namespace) }
      end
    end

    context 'when the default Duo namespace is nil' do
      before do
        allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(nil)
      end

      it 'returns nil' do
        expect(authorizer.governing_namespace).to be_nil
      end
    end
  end

  describe '#billable_duo_namespace' do
    let_it_be_with_refind(:user) { create(:user) }
    let(:authorizer) { described_class.new(user) }
    let_it_be(:namespace) { create(:group) }

    before do
      allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(namespace)
    end

    it 'is an alias for governing_namespace' do
      expect(authorizer.billable_duo_namespace).to eq(namespace)
      expect(authorizer.billable_duo_namespace).to eq(authorizer.governing_namespace)
    end

    it 'passes scope parameter through' do
      scope_group = create(:group)
      scope_group.add_developer(user)

      expect(authorizer.billable_duo_namespace(scope_group)).to eq(scope_group)
      expect(authorizer.billable_duo_namespace(scope_group)).to eq(authorizer.governing_namespace(scope_group))
    end
  end

  describe '#check_access_through_namespace', :use_clean_rails_redis_caching do
    let_it_be_with_refind(:user) { create(:user) }

    let(:feature_name) { :explain_vulnerability }
    let(:current_namespace) { nil }
    let(:authorizer) { described_class.new(user) }

    subject(:check) { authorizer.check_access_through_namespace(feature_name, current_namespace) }

    context 'when ai_feature does not exist' do
      let(:feature_name) { :invalid_feature }

      it { is_expected.to be_nil }
    end

    context 'when on SaaS', :saas_gitlab_com_subscriptions do
      shared_examples 'checking namespace access rules', :request_store do
        context 'when namespace has group-based rules' do
          let_it_be_with_refind(:subgroup) { create(:group, parent: namespace_to_check) }

          let_it_be(:rule) do
            create(
              :ai_namespace_feature_access_rules,
              :duo_classic,
              root_namespace: namespace_to_check,
              through_namespace: subgroup
            )
          end

          context 'when user is part of group that gives them access' do
            before_all do
              subgroup.add_guest(user)
            end

            it 'returns allowed response' do
              expect(check).to be_allowed
              expect(check.namespace_ids).to match_array([namespace_to_check.id])

              cache_key = ['users', user.id, described_class::DUO_FEATURE_ENABLED_THROUGH_NAMESPACE_CACHE_KEY,
                namespace_to_check.id, :duo_classic]

              expect(Rails.cache.fetch(cache_key)).to be true
            end
          end

          context 'when user is not part of any configured group' do
            it { is_expected.not_to be_allowed }
          end
        end

        context 'when namespace does not have group-based rules' do
          it { is_expected.to be_nil }
        end
      end

      let_it_be(:default_namespace) { create(:group).tap { |ns| ns.add_guest(user) } }

      context 'when current namespace is provided' do
        let_it_be(:root_namespace) { create(:group) }

        let(:current_namespace) { root_namespace }

        context 'when user is part of current namespace' do
          before_all do
            root_namespace.add_guest(user)
          end

          it_behaves_like 'checking namespace access rules' do
            let_it_be(:namespace_to_check) { root_namespace }
          end
        end

        context 'when user is not part of current namespace' do
          context 'when user has default namespace' do
            before do
              allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(default_namespace)
            end

            it_behaves_like 'checking namespace access rules' do
              let_it_be(:namespace_to_check) { default_namespace }
            end

            context 'when user does not have default namespace' do
              before do
                allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(nil)
              end

              it { is_expected.to be_nil }
            end
          end
        end
      end

      context 'when current namespace is not provided' do
        context 'when user has default namespace' do
          before do
            allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(default_namespace)
          end

          it_behaves_like 'checking namespace access rules' do
            let_it_be(:namespace_to_check) { default_namespace }
          end

          context 'when user does not have default namespace' do
            before do
              allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(nil)
            end

            it { is_expected.to be_nil }
          end
        end
      end

      context 'when checking multiple features for the same namespace' do
        let_it_be(:root_namespace) { create(:group, guests: user) }
        let_it_be(:subgroup) { create(:group, parent: root_namespace, guests: user) }

        before do
          create(
            :ai_namespace_feature_access_rules,
            :duo_classic,
            root_namespace: root_namespace,
            through_namespace: subgroup
          )
        end

        it 'does not issue additional queries after the first check', :request_store, :use_sql_query_cache do
          ApplicationRecord.uncached do
            authorizer.check_access_through_namespace(:explain_vulnerability, root_namespace)
          end

          queries = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            ApplicationRecord.uncached do
              authorizer.check_access_through_namespace(:summarize_review, root_namespace)
            end
          end

          expect(queries.count).to eq(0)
        end
      end
    end

    context 'when on self-managed' do
      let_it_be(:ns) { create(:group).tap { |n| n.add_guest(user) } }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      context 'when no rules exist' do
        it { is_expected.to be_nil }
      end

      context 'with existing rules' do
        let_it_be(:rule) do
          create(:ai_instance_accessible_entity_rules, :duo_classic, through_namespace: ns)
        end

        context 'when ai feature rules exist' do
          subject(:is_allowed) { check.allowed? }

          context 'when allowed by an existing rule' do
            it { is_expected.to be true }
          end

          context 'when no existing rules allow the user' do
            let(:feature_name) { :duo_workflow }

            it { is_expected.to be false }
          end
        end
      end
    end
  end

  describe '#check_dap_self_hosted_feature' do
    let!(:user) { build_stubbed(:user) }
    let_it_be(:self_hosted_model) do
      create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
    end

    let(:expected_allowed) { true }
    let(:expected_enablement_type) { nil }
    let(:expected_response) do
      ::Ai::UserAuthorizable::Response.new(
        allowed?: expected_allowed,
        namespace_ids: [],
        enablement_type: expected_enablement_type,
        authorized_by_duo_core: false
      )
    end

    subject(:check_dap) { described_class.new(user).send(:check_dap_self_hosted_feature, feature_setting) }

    context 'when feature_setting is nil' do
      let(:feature_setting) { nil }

      it { is_expected.to be_nil }
    end

    context 'when feature_setting is not self-hosted' do
      let_it_be(:feature_setting) do
        build(:ai_feature_setting, feature: :code_generations, self_hosted_model: nil)
      end

      before do
        allow(feature_setting).to receive(:self_hosted?).and_return(false)
      end

      it { is_expected.to be_nil }
    end

    context 'when feature_setting is self-hosted but not a DAP feature' do
      let_it_be(:feature_setting) do
        create(:ai_feature_setting, feature: :code_generations, self_hosted_model: self_hosted_model)
      end

      it { is_expected.to be_nil }
    end

    context 'when feature_setting is self-hosted DAP (duo_agent_platform)' do
      let_it_be(:feature_setting) do
        create(:ai_feature_setting, feature: :duo_agent_platform, self_hosted_model: self_hosted_model)
      end

      context 'with offline cloud license' do
        let(:license_double) do
          instance_double(License, offline_cloud_license?: true, online_cloud_license?: false)
        end

        before do
          allow(License).to receive(:current).and_return(license_double)
        end

        context 'when no self-hosted DAP purchases exist' do
          let(:expected_allowed) { false }

          it { is_expected.to eq expected_response }
        end

        context 'when self-hosted DAP add-on exist' do
          let_it_be(:dap_add_on) { create(:gitlab_subscription_add_on, :self_hosted_dap) }
          let_it_be(:dap_purchase) do
            create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: dap_add_on)
          end

          let(:expected_allowed) { true }
          let(:expected_enablement_type) { "self_hosted_dap" }

          it { is_expected.to eq expected_response }
        end
      end

      context 'with online cloud license' do
        let(:expected_allowed) { true }
        let(:expected_enablement_type) { "self_hosted_usage_billing" }

        let(:license_double) do
          instance_double(License, offline_cloud_license?: false, online_cloud_license?: true)
        end

        before do
          allow(License).to receive(:current).and_return(license_double)
        end

        it { is_expected.to eq expected_response }
      end
    end

    context 'when feature_setting is self-hosted DAP (duo_agent_platform_agentic_chat)' do
      let_it_be(:feature_setting) do
        create(:ai_feature_setting, feature: :duo_agent_platform_agentic_chat, self_hosted_model: self_hosted_model)
      end

      let(:expected_allowed) { true }
      let(:expected_enablement_type) { "self_hosted_usage_billing" }

      before do
        allow(License).to receive(:current).and_return(nil)
      end

      it { is_expected.to eq expected_response }
    end

    context 'when feature_setting is self-hosted DAP (duo_developer)' do
      let_it_be(:feature_setting) do
        create(:ai_feature_setting, feature: :duo_developer, self_hosted_model: self_hosted_model)
      end

      let(:expected_allowed) { true }
      let(:expected_enablement_type) { "self_hosted_usage_billing" }

      before do
        allow(License).to receive(:current).and_return(nil)
      end

      it { is_expected.to eq expected_response }
    end

    context 'when feature_setting is self-hosted code generation feature' do
      let_it_be(:feature_setting) do
        create(:ai_feature_setting, feature: :code_generations, self_hosted_model: self_hosted_model)
      end

      context 'with online cloud license' do
        let(:expected_allowed) { true }
        let(:expected_enablement_type) { "self_hosted_usage_billing" }

        let(:license_double) do
          instance_double(License, offline_cloud_license?: false, online_cloud_license?: true)
        end

        before do
          allow(License).to receive(:current).and_return(license_double)
        end

        it { is_expected.to eq expected_response }
      end

      context 'without online cloud license' do
        let(:license_double) do
          instance_double(License, offline_cloud_license?: true, online_cloud_license?: false)
        end

        before do
          allow(License).to receive(:current).and_return(license_double)
        end

        it { is_expected.to be_nil }
      end
    end
  end

  describe '#dap_identity_verification_required?', :request_store do
    let_it_be(:user) { create(:user) }
    let_it_be_with_reload(:container) { create(:group, guests: user) }

    let(:identity_verified) { false }
    let(:entitled) { true }
    let(:enablement_type) { 'duo_core' }
    let(:entitlement) do
      ::Ai::UserAuthorizable::Response.new(
        allowed?: entitled, namespace_ids: [], enablement_type: enablement_type, authorized_by_duo_core: false
      )
    end

    # With a request store, the `AuthorizeDuo` entitlement lookup resolves to this same instance.
    let(:authorizer) { described_class.for(user) }

    subject(:verification_required) { authorizer.dap_identity_verification_required?(container) }

    before do
      allow(user).to receive(:identity_verified?).and_return(identity_verified)
      allow(authorizer).to receive(:duo_entitlement)
        .with(:duo_agent_platform, root_namespace: container).and_return(entitlement)
    end

    context 'when access is unpaid and the user has not verified' do
      let(:identity_verified) { false }
      let(:entitled) { true }
      let(:enablement_type) { 'duo_core' }

      it { is_expected.to be(true) }
    end

    context 'when duo features are disabled for the container' do
      before do
        container.namespace_settings.update!(duo_features_enabled: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when there is no container' do
      let(:container) { nil }

      it { is_expected.to be(false) }
    end

    context 'when the user has already verified' do
      let(:identity_verified) { true }

      it { is_expected.to be(false) }
    end

    context 'when access is paid' do
      let(:enablement_type) { 'gitlab_credits' }

      it { is_expected.to be(false) }
    end

    context 'when not entitled to the platform' do
      let(:entitled) { false }

      it { is_expected.to be(false) }
    end

    context 'when `dap_require_identity_verification` feature flag is disabled' do
      before do
        stub_feature_flags(dap_require_identity_verification: false)
      end

      it { is_expected.to be(false) }
    end

    context 'with more than one container' do
      let_it_be_with_reload(:other_container) { create(:group, guests: user) }

      before do
        other_container.namespace_settings.update!(duo_features_enabled: false)
      end

      it 'evaluates each container independently' do
        expect(authorizer.dap_identity_verification_required?(container)).to be(true)
        expect(authorizer.dap_identity_verification_required?(other_container)).to be(false)
      end
    end

    it 'resolves the entitlement once for repeated calls' do
      expect(authorizer).to receive(:duo_entitlement).once.and_return(entitlement)

      2.times { authorizer.dap_identity_verification_required?(container) }
    end
  end

  describe '#default_duo_namespace' do
    let_it_be(:user) { create(:user) }

    subject(:default_duo_namespace) { described_class.new(user).default_duo_namespace }

    it 'delegates to user_preference.duo_default_namespace_with_fallback' do
      expect(user.user_preference).to receive(:duo_default_namespace_with_fallback)

      default_duo_namespace
    end
  end

  describe '#duo_agent_platform_enabled_via_credits?' do
    let_it_be(:user) { create(:user) }

    subject(:result) { described_class.new(user).duo_agent_platform_enabled_via_credits? }

    context 'when self-managed' do
      before do
        create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: nil)
        Ai::Setting.for_organization(user.organization).update!(duo_agent_platform_enabled: dap_enabled)
      end

      context 'when duo_agent_platform is enabled at the instance level' do
        let(:dap_enabled) { true }

        it { is_expected.to be true }
      end

      context 'when duo_agent_platform is disabled at the instance level' do
        let(:dap_enabled) { false }

        it { is_expected.to be false }
      end

      context 'when there are no credits purchases' do
        let(:dap_enabled) { true }

        before do
          GitlabSubscriptions::AddOnPurchase.for_gitlab_credits.delete_all
        end

        it { is_expected.to be false }
      end
    end

    context 'when SaaS', :saas do
      let_it_be(:group) { create(:group, developers: user) }
      let_it_be(:purchase) do
        create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: group)
      end

      context 'when duo_agent_platform is enabled on the namespace' do
        before_all do
          create(:namespace_ai_settings, namespace: group, feature_settings: { duo_agent_platform_enabled: true })
        end

        it { is_expected.to be true }
      end

      context 'when duo_agent_platform is disabled on the namespace' do
        before_all do
          create(:namespace_ai_settings, namespace: group, feature_settings: { duo_agent_platform_enabled: false })
        end

        it { is_expected.to be false }
      end

      context 'when a purchase has a nil namespace' do
        before do
          nil_namespace_purchase = instance_double(GitlabSubscriptions::AddOnPurchase, namespace: nil)
          allow_next_instance_of(described_class) do |authorizer|
            allow(authorizer).to receive(:gitlab_credits_purchases).and_return([nil_namespace_purchase])
          end
        end

        it { is_expected.to be false }
      end

      it 'does not cause N+1 queries when multiple purchases exist', :request_store, :use_sql_query_cache do
        gitlab_credits_add_on = purchase.add_on
        group2 = create(:group)
        group2.add_developer(user)
        create(:gitlab_subscription_add_on_purchase, :active, namespace: group2, add_on: gitlab_credits_add_on)
        create(:namespace_ai_settings, namespace: group, feature_settings: { duo_agent_platform_enabled: false })
        create(:namespace_ai_settings, namespace: group2, feature_settings: { duo_agent_platform_enabled: false })

        # Warm-up to flush one-time initialization queries
        ApplicationRecord.uncached { described_class.new(user).duo_agent_platform_enabled_via_credits? }

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          ApplicationRecord.uncached { described_class.new(user).duo_agent_platform_enabled_via_credits? }
        end

        group3 = create(:group)
        group3.add_developer(user)
        create(:gitlab_subscription_add_on_purchase, :active, namespace: group3, add_on: gitlab_credits_add_on)
        create(:namespace_ai_settings, namespace: group3, feature_settings: { duo_agent_platform_enabled: false })

        expect do
          ApplicationRecord.uncached { described_class.new(user).duo_agent_platform_enabled_via_credits? }
        end.to issue_same_number_of_queries_as(control)
      end
    end
  end

  describe '#duo_available_namespace_ids' do
    let_it_be(:user) { create(:user) }

    subject(:duo_namespace_ids) { described_class.new(user).duo_available_namespace_ids }

    shared_examples 'returns IDs of namespaces with duo add-on' do
      let_it_be(:gitlab_duo_add_on) { create(:gitlab_subscription_add_on, add_on_type) }

      let_it_be(:expired_gitlab_duo_purchase) do
        create(:gitlab_subscription_add_on_purchase, expires_on: 1.day.ago, add_on: gitlab_duo_add_on)
      end

      let_it_be_with_reload(:active_gitlab_duo_purchase) do
        create(:gitlab_subscription_add_on_purchase, add_on: gitlab_duo_add_on)
      end

      context 'when the user has an active assigned duo seat' do
        it 'returns the namespace ID' do
          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: active_gitlab_duo_purchase
          )

          expect(duo_namespace_ids).to eq([active_gitlab_duo_purchase.namespace_id])
        end
      end

      context 'when the user belongs to multiple namespaces with an active assigned duo seat' do
        let_it_be(:active_gitlab_duo_pro_purchase_2) do
          create(:gitlab_subscription_add_on_purchase, add_on: gitlab_duo_add_on)
        end

        it 'returns the namespace IDs' do
          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: active_gitlab_duo_purchase
          )

          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: active_gitlab_duo_pro_purchase_2
          )

          expect(duo_namespace_ids)
            .to contain_exactly(active_gitlab_duo_purchase.namespace_id,
              active_gitlab_duo_pro_purchase_2.namespace_id)
        end
      end

      context 'when the user has an expired assigned duo seat' do
        it 'returns empty' do
          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: expired_gitlab_duo_purchase
          )

          expect(duo_namespace_ids).to be_empty
        end
      end

      context 'when the user has no add on seat assignments' do
        it 'returns empty' do
          expect(duo_namespace_ids).to be_empty
        end
      end
    end

    context 'when user has duo pro add-on' do
      it_behaves_like 'returns IDs of namespaces with duo add-on' do
        let_it_be(:add_on_type) { :duo_pro }
      end
    end

    context 'when user has duo enterprise add-on' do
      it_behaves_like 'returns IDs of namespaces with duo add-on' do
        let_it_be(:add_on_type) { :duo_enterprise }
      end
    end

    context 'when user has duo core add-on' do
      it_behaves_like 'returns IDs of namespaces with duo add-on' do
        let_it_be(:add_on_type) { :duo_core }
      end
    end
  end

  describe '#code_suggestions_turned_off_by_all_namespaces?', :use_clean_rails_redis_caching do
    let_it_be(:user) { create(:user) }
    let_it_be(:purchase) { create(:gitlab_subscription_add_on_purchase, :duo_pro) }
    let_it_be(:other_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_enterprise) }

    subject(:turned_off) { described_class.new(user).code_suggestions_turned_off_by_all_namespaces? }

    def turn_code_suggestions_off(namespace)
      NamespaceSetting.find_by(namespace_id: namespace.id).update!(duo_code_suggestions_availability: false)
    end

    before do
      stub_saas_features(gitlab_com_subscriptions: true)
      create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: purchase)
    end

    it { is_expected.to be(false) }

    context 'when the namespace of the seat turned Code Suggestions off' do
      before do
        turn_code_suggestions_off(purchase.namespace)
      end

      it { is_expected.to be(true) }

      context 'when not on GitLab.com' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it { is_expected.to be(false) }
      end

      context 'when the setting is off but not locked' do
        before do
          NamespaceSetting.find_by(namespace_id: purchase.namespace_id)
            .update!(lock_duo_code_suggestions_enabled: false)
        end

        it { is_expected.to be(true) }
      end

      context 'when another namespace gives the user a seat' do
        before do
          create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: other_purchase)
        end

        it { is_expected.to be(false) }

        context 'when that namespace also turned Code Suggestions off' do
          before do
            turn_code_suggestions_off(other_purchase.namespace)
          end

          it { is_expected.to be(true) }
        end
      end

      context 'when the user gets a seat in another namespace after the first check' do
        it 'does not use a cached list of seats' do
          expect(described_class.new(user).code_suggestions_turned_off_by_all_namespaces?).to be(true)

          create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: other_purchase)

          expect(described_class.new(user).code_suggestions_turned_off_by_all_namespaces?).to be(false)
        end
      end

      context 'when the user is a member of another top-level group' do
        let_it_be_with_reload(:other_group) { create(:group, developers: user) }

        it { is_expected.to be(false) }

        context 'when that group also turned Code Suggestions off' do
          before do
            turn_code_suggestions_off(other_group)
          end

          it { is_expected.to be(true) }
        end
      end
    end

    context 'when no namespace gives the user access' do
      subject(:turned_off) { described_class.new(create(:user)).code_suggestions_turned_off_by_all_namespaces? }

      it { is_expected.to be(false) }
    end

    context 'when the namespaces need more than one batch' do
      def namespace_settings_count_queries
        ActiveRecord::QueryRecorder.new { turned_off }.log.count do |query|
          query.include?('COUNT(*) FROM "namespace_settings"')
        end
      end

      before do
        stub_const("#{described_class}::CODE_SUGGESTIONS_TURNED_OFF_BATCH_SIZE", 1)
        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: other_purchase)
      end

      it 'stops at the first batch that has a namespace with Code Suggestions on', :aggregate_failures do
        expect(namespace_settings_count_queries).to eq(1)
        expect(turned_off).to be(false)
      end

      context 'when one namespace turned Code Suggestions off' do
        before do
          turn_code_suggestions_off(purchase.namespace)
        end

        it { is_expected.to be(false) }
      end

      context 'when all namespaces turned Code Suggestions off' do
        before do
          turn_code_suggestions_off(purchase.namespace)
          turn_code_suggestions_off(other_purchase.namespace)
        end

        it 'checks each batch', :aggregate_failures do
          expect(namespace_settings_count_queries).to eq(2)
          expect(turned_off).to be(true)
        end
      end
    end
  end

  describe '#duo_core_ids_via_namespace_settings', :saas_gitlab_com_subscriptions do
    let_it_be(:group_with_duo_core) do
      create(:group).tap { |g| g.namespace_settings.update!(duo_core_features_enabled: true) }
    end

    let_it_be(:group_without_duo_core) { create(:group) }
    let_it_be(:user) { create(:user, developer_of: [group_with_duo_core, group_without_duo_core]) }
    let_it_be(:user_without_duo_core) { create(:user, developer_of: group_without_duo_core) }

    subject(:duo_core_ids) { described_class.new(user).duo_core_ids_via_namespace_settings }

    it 'returns the ids of the groups with Duo Core enabled' do
      expect(duo_core_ids).to contain_exactly(group_with_duo_core.id)
    end

    context 'when the user has no group with Duo Core enabled' do
      let(:user) { user_without_duo_core }

      it { is_expected.to eq([]) }
    end

    context 'when on self managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it { is_expected.to eq([]) }
    end
  end

  describe '#duo_entitlement' do
    let_it_be_with_refind(:user) { create(:user) }
    let_it_be(:gitlab_add_on) { create(:gitlab_subscription_add_on) }
    let_it_be(:active_gitlab_purchase) do
      create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: gitlab_add_on)
    end

    let(:ai_feature) { :my_feature }
    let(:unit_primitive) { build(:cloud_connector_unit_primitive, name: ai_feature, add_ons: %w[duo_pro]) }
    let(:denied_response) do
      ::Ai::UserAuthorizable::Response.new(allowed?: false, namespace_ids: [], authorized_by_duo_core: false)
    end

    subject(:entitlement) { described_class.new(user).duo_entitlement(ai_feature) }

    before do
      stub_const("Gitlab::Llm::Utils::AiFeaturesCatalogue::LIST", { ai_feature => { maturity: :ga } })

      allow(unit_primitive).to receive(:cut_off_date).and_return(Time.current - 1.month)
      allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name).with(ai_feature)
        .and_return(unit_primitive)
    end

    context 'when the AI feature is missing' do
      before do
        stub_const("Gitlab::Llm::Utils::AiFeaturesCatalogue::LIST", {})
        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: active_gitlab_purchase)
      end

      it { is_expected.to eq(denied_response) }
    end

    context 'when the user has no seat' do
      it { is_expected.to eq(denied_response) }
    end

    context 'when the user has an active assigned seat' do
      before do
        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: active_gitlab_purchase)
      end

      it 'allows the feature through the seat' do
        expect(entitlement).to eq(
          ::Ai::UserAuthorizable::Response.new(
            allowed?: true,
            namespace_ids: [],
            enablement_type: 'duo_pro',
            authorized_by_duo_core: false
          )
        )
      end

      it 'freezes the seat lookup response before it is cached', :request_store do
        expect(described_class.for(user).duo_entitlement(ai_feature)).to be_frozen
      end
    end

    context 'when a self-hosted DAP purchase covers the unit primitive' do
      let(:unit_primitive) do
        build(:cloud_connector_unit_primitive, name: ai_feature, add_ons: %w[duo_pro self_hosted_dap])
      end

      before do
        create(:gitlab_subscription_add_on_purchase, :self_hosted_dap, :self_managed)
      end

      it 'allows the feature without a seat assignment' do
        expect(entitlement).to have_attributes(allowed?: true, enablement_type: 'self_hosted_dap')
      end
    end

    context 'when the unit primitive has no add-ons' do
      let(:unit_primitive) { build(:cloud_connector_unit_primitive, name: ai_feature, add_ons: nil) }

      it { is_expected.to eq(denied_response) }
    end

    context 'when user is a composite identity service account', :request_store do
      let_it_be(:scoped_user) { create(:user) }
      let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      before do
        ::Gitlab::Auth::Identity.new(service_account).link!(scoped_user)
      end

      it 'delegates to the scoped human user' do
        scoped_response = ::Ai::UserAuthorizable::Response.new(
          allowed?: true, namespace_ids: [], authorized_by_duo_core: false
        )
        allow(described_class.for(scoped_user)).to receive(:duo_entitlement)
          .with(ai_feature, unit_primitive_name: nil, licensed_feature: :ai_features, feature_setting: nil,
            root_namespace: nil)
          .and_return(scoped_response)

        expect(described_class.for(service_account).duo_entitlement(ai_feature)).to eq(scoped_response)
      end
    end

    context 'when user is a composite identity service account without a linked identity' do
      let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      it 'does not delegate and evaluates normally' do
        expect(described_class.new(service_account).duo_entitlement(ai_feature)).to eq(denied_response)
      end
    end
  end

  describe '#duo_foundational_agents_container' do
    let_it_be_with_refind(:user) { create(:user) }
    let_it_be(:namespace) { create(:group) }
    let_it_be(:organization) { create(:organization) }
    let(:scope) { nil }

    subject(:container) { described_class.new(user).duo_foundational_agents_container(scope) }

    before do
      allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(namespace)
    end

    context 'on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        allow(::Organizations::Organization).to receive(:default_organization).and_return(organization)
      end

      it { is_expected.to eq(organization) }

      context 'with a scope' do
        let(:scope) { create(:group) }

        it 'ignores the scope argument' do
          expect(container).to eq(organization)
        end
      end
    end

    context 'on SaaS' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true)
      end

      it 'returns the governing namespace' do
        expect(container).to eq(namespace)
      end

      context 'with a scope' do
        let(:scope) { create(:group, developers: user) }

        it 'passes the scope through to governing_namespace' do
          expect(container).to eq(scope)
        end
      end
    end
  end
end
