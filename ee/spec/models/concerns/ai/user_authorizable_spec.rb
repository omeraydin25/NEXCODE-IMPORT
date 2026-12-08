# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::UserAuthorizable, feature_category: :ai_abstraction_layer do
  before do
    allow(Ability).to receive(:allowed?).and_call_original
  end

  let_it_be_with_refind(:user) { create(:user) }

  let(:expected_allowed) { true }
  let(:expected_namespace_ids) { [] }
  let(:expected_namespace_ids_from_all_addons) { expected_namespace_ids }
  let(:expected_enablement_type) { nil }
  let(:expected_authorized_by_duo_core) { false }
  let(:expected_response) do
    described_class::Response.new(
      allowed?: expected_allowed,
      namespace_ids: expected_namespace_ids,
      namespace_ids_from_all_addons: expected_namespace_ids_from_all_addons,
      enablement_type: expected_enablement_type,
      authorized_by_duo_core: expected_authorized_by_duo_core)
  end

  describe '#allowed_to_use' do
    shared_examples_for 'checking assigned seats' do
      context 'when the AI feature is missing' do
        let(:expected_allowed) { false }

        before do
          stub_const("Gitlab::Llm::Utils::AiFeaturesCatalogue::LIST", {})
        end

        it { is_expected.to eq expected_response }
      end

      context 'when the user has an active assigned seat' do
        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { allowed_by_namespace_ids }
        let(:expected_enablement_type) { 'duo_pro' }

        before do
          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: active_gitlab_purchase
          )
        end

        it { is_expected.to eq expected_response }
      end

      context 'when the user has an active assigned duo enterprise seat' do
        let_it_be_with_reload(:enterprise_gitlab_add_on) { create(:gitlab_subscription_add_on, :duo_enterprise) }
        let_it_be_with_reload(:enterprise_gitlab_purchase) do
          create(:gitlab_subscription_add_on_purchase, add_on: enterprise_gitlab_add_on)
        end

        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { Array(enterprise_gitlab_purchase.namespace_id) }
        let(:expected_enablement_type) { 'duo_enterprise' }
        let(:unit_primitive_add_ons) { %w[duo_enterprise] }

        before do
          enterprise_gitlab_purchase.update!(namespace: namespace)
          namespace&.add_owner(user)

          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: enterprise_gitlab_purchase
          )
        end

        it { is_expected.to eq expected_response }
      end

      context 'when the user has a Duo Core subscription' do
        let_it_be_with_reload(:active_gitlab_purchase) do
          create(:gitlab_subscription_add_on_purchase, :duo_core)
        end

        let(:expected_allowed) { true }
        let(:expected_enablement_type) { 'duo_core' }
        let(:expected_namespace_ids) { allowed_by_namespace_ids }
        let(:expected_authorized_by_duo_core) { true }
        let(:free_access) { false }
        let(:unit_primitive_add_ons) { %w[duo_pro duo_core] }

        it { is_expected.to eq expected_response }

        context 'when the feature requires identity verification' do
          let(:ai_feature) { :duo_agent_platform }

          before do
            allow(user).to receive(:identity_verified?).and_return(false)
          end

          it 'denies access' do
            expect(allowed_to_use).not_to be_allowed
          end

          context 'when identity verification is skipped' do
            before do
              stub_feature_flags(dap_require_identity_verification: false)
            end

            it 'allows access' do
              expect(allowed_to_use).to be_allowed
            end
          end
        end

        context 'when access is denied' do
          let(:allowed_by_namespace_ids) { [] }
          let(:expected_allowed) { false }
          let(:expected_enablement_type) { nil }
          let(:expected_authorized_by_duo_core) { false }

          context 'when user is not active' do
            let(:user) { create(:user, :blocked) }

            it { is_expected.to eq expected_response }
          end

          context 'when user is is a bot' do
            let(:user) { create(:user, :bot) }

            it { is_expected.to eq expected_response }
          end

          context 'when duo_core_features_enabled is false' do
            let(:duo_core_features_enabled) { false }

            it { is_expected.to eq expected_response }
          end

          context 'when the Duo unit primitive is not available through Duo Core' do
            let(:unit_primitive_add_ons) { %w[duo_pro] }

            it { is_expected.to eq expected_response }
          end
        end
      end

      context 'when the user has a GitLab Credits subscription' do
        let_it_be_with_reload(:active_gitlab_purchase) do
          create(:gitlab_subscription_add_on_purchase, :gitlab_credits)
        end

        let(:expected_allowed) { true }
        let(:expected_enablement_type) { 'gitlab_credits' }
        let(:expected_namespace_ids) { allowed_by_namespace_ids }
        let(:expected_authorized_by_duo_core) { false }
        let(:free_access) { false }
        let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }

        it { is_expected.to eq expected_response }

        context 'when user is not active' do
          let(:user) { create(:user, :blocked) }
          let(:allowed_by_namespace_ids) { [] }
          let(:expected_allowed) { false }
          let(:expected_enablement_type) { nil }

          it { is_expected.to eq expected_response }
        end

        context 'when user is a bot' do
          let(:user) { create(:user, :bot) }
          let(:allowed_by_namespace_ids) { [] }
          let(:expected_allowed) { false }
          let(:expected_enablement_type) { nil }

          it { is_expected.to eq expected_response }
        end

        context 'when the unit primitive is not available through GitLab Credits' do
          let(:unit_primitive_add_ons) { %w[duo_pro] }
          let(:allowed_by_namespace_ids) { [] }
          let(:expected_allowed) { false }
          let(:expected_enablement_type) { nil }

          it { is_expected.to eq expected_response }
        end

        context 'when the user has no active GitLab Credits purchase' do
          let(:expected_allowed) { false }
          let(:expected_enablement_type) { nil }
          let(:expected_namespace_ids) { [] }

          before do
            active_gitlab_purchase.update!(expires_on: 1.day.ago)
          end

          it { is_expected.to eq expected_response }
        end
      end

      context "when the user doesn't have an active assigned seat and free access is not available" do
        let(:free_access) { false }
        let(:expected_allowed) { false }

        it { is_expected.to eq expected_response }

        context 'when the user has an expired seat' do
          before do
            create(
              :gitlab_subscription_user_add_on_assignment,
              user: user,
              add_on_purchase: expired_gitlab_purchase
            )
          end

          it { is_expected.to eq expected_response }
        end
      end

      context 'when checking add-on purchases with mixed add-on types' do
        let(:unit_primitive_add_ons) { %w[duo_pro] }

        context 'when user is assigned to duo_pro' do
          let(:expected_allowed) { true }
          let(:expected_namespace_ids) { [active_gitlab_purchase.namespace_id].compact }
          let(:expected_enablement_type) { 'duo_pro' }

          before do
            create(
              :gitlab_subscription_user_add_on_assignment,
              user: user,
              add_on_purchase: active_gitlab_purchase
            )
          end

          it { is_expected.to eq expected_response }
        end
      end
    end

    let(:ai_feature) { :my_feature }
    let(:duo_core_features_enabled) { true }
    let(:unit_primitive_name) { ai_feature }
    let(:maturity) { :ga }
    let(:free_access) { true }
    let(:unit_primitive_add_ons) { %w[duo_pro] }
    let(:licensed_feature) { :ai_features }
    let(:unit_primitive) do
      build(:cloud_connector_unit_primitive, name: unit_primitive_name, add_ons: unit_primitive_add_ons)
    end

    let(:root_namespace) { nil }

    let_it_be(:gitlab_add_on) { create(:gitlab_subscription_add_on) }
    let_it_be(:expired_gitlab_purchase) do
      create(:gitlab_subscription_add_on_purchase, expires_on: 1.day.ago, add_on: gitlab_add_on)
    end

    let_it_be_with_reload(:active_gitlab_purchase) do
      create(:gitlab_subscription_add_on_purchase, add_on: gitlab_add_on)
    end

    before do
      stub_const("Gitlab::Llm::Utils::AiFeaturesCatalogue::LIST", { ai_feature => { maturity: maturity } })

      allow(unit_primitive).to receive(:cut_off_date).and_return(free_access ? nil : (Time.current - 1.month))

      allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name).with(unit_primitive_name)
        .and_return(unit_primitive)
    end

    subject(:allowed_to_use) { user.allowed_to_use(ai_feature, root_namespace: root_namespace) }

    context 'when called more than once in the same request', :request_store, :saas do
      let(:namespace) { active_gitlab_purchase.namespace }

      before do
        namespace.add_owner(user)

        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: active_gitlab_purchase)
      end

      it 'checks the namespace access again for a different root namespace' do
        expect(::Ai::UserAuthorizer.for(user)).to receive(:check_access_through_namespace).twice.and_call_original

        user.allowed_to_use(ai_feature)
        user.allowed_to_use(ai_feature, root_namespace: namespace)
      end

      it 'looks up the add-on seats once for different root namespaces' do
        expect(GitlabSubscriptions::AddOnPurchase).to receive(:for_active_add_ons).once.and_call_original

        user.allowed_to_use(ai_feature)
        user.allowed_to_use(ai_feature, root_namespace: namespace)
      end

      it 'looks up the add-on seats once for a user without a seat' do
        user_without_seat = create(:user)

        expect(GitlabSubscriptions::AddOnPurchase).to receive(:for_active_add_ons).once.and_call_original

        expect(user_without_seat.allowed_to_use(ai_feature)).not_to be_allowed
        expect(user_without_seat.allowed_to_use(ai_feature, root_namespace: namespace)).not_to be_allowed
      end

      it 'checks the namespace access again when the application context changes' do
        project = create(:project)

        expect(::Ai::UserAuthorizer.for(user)).to receive(:check_access_through_namespace).twice.and_call_original

        user.allowed_to_use(ai_feature)
        Gitlab::ApplicationContext.with_context(project: project) { user.allowed_to_use(ai_feature) }
      end

      it 'returns a frozen response, because it is shared within the request' do
        response = user.allowed_to_use(ai_feature)

        expect(response).to be_frozen
        expect(response.namespace_ids).to be_frozen
        expect(response.namespace_ids_from_all_addons).to be_frozen
      end

      it 'freezes the seat lookup response before it is cached' do
        expect(::Ai::UserAuthorizer.for(user).duo_entitlement(ai_feature)).to be_frozen
      end
    end

    context 'when there is no request store' do
      it 'does not keep the response between calls' do
        first_response = user.allowed_to_use(ai_feature)

        expect(user.allowed_to_use(ai_feature)).not_to be(first_response)
      end
    end

    context 'when on Gitlab.com instance', :saas do
      let(:namespace) { active_gitlab_purchase.namespace }
      let(:allowed_by_namespace_ids) { [namespace.id] }

      before do
        namespace.add_owner(user)
      end

      context 'when user has both Duo Core and Pro, expected_namespace_ids_from_all_addons cover both' do
        let(:unit_primitive_add_ons) { %w[duo_pro duo_core] }
        let(:expected_namespace_ids) { [duo_pro_purchase.namespace.id] }
        let(:expected_namespace_ids_from_all_addons) { expected_namespace_ids + [duo_core_purchase.namespace.id] }
        let(:expected_enablement_type) { 'duo_pro' }

        let(:duo_pro_purchase) { active_gitlab_purchase }
        let_it_be_with_reload(:duo_core_purchase) do
          add_on = create(:gitlab_subscription_add_on, :duo_core)
          create(:gitlab_subscription_add_on_purchase, add_on: add_on)
        end

        before do
          duo_core_purchase.namespace.add_guest(user)
          duo_core_purchase.namespace.namespace_settings.update!(duo_core_features_enabled: true)

          create(
            :gitlab_subscription_user_add_on_assignment,
            user: user,
            add_on_purchase: duo_pro_purchase
          )
        end

        it { is_expected.to eq expected_response }
      end

      include_examples 'checking assigned seats' do
        before do
          namespace.namespace_settings.update!(
            duo_core_features_enabled: duo_core_features_enabled
          )
        end

        context 'when namespace access rules are in place' do
          let_it_be_with_refind(:namespace) { active_gitlab_purchase.namespace }
          let_it_be(:ns) { namespace }
          let_it_be_with_refind(:subgroup) { create(:group, parent: ns) }
          let_it_be(:rule) do
            create(
              :ai_namespace_feature_access_rules,
              :duo_classic,
              root_namespace: ns,
              through_namespace: subgroup
            )
          end

          let(:ai_feature) { :explain_vulnerability }
          let(:root_namespace) { ns }

          before_all do
            create(
              :gitlab_subscription_user_add_on_assignment,
              user: user,
              add_on_purchase: active_gitlab_purchase
            )
          end

          context 'when user has no group that would grant them access' do
            let(:expected_allowed) { false }
            let(:expected_namespace_ids) { [ns.id] }
            let(:expected_enablement_type) { 'dap_group_membership' }
            let(:authorized_by_duo_core) { false }

            it 'is not allowed and does not perform seat checks' do
              is_expected.to eq expected_response
            end
          end

          context 'when user is part of the namespace and subgroup that grants access' do
            before_all do
              subgroup.add_guest(user)
            end

            let(:expected_allowed) { true }
            let(:expected_namespace_ids) { allowed_by_namespace_ids }
            let(:expected_enablement_type) { 'duo_pro' }

            it 'performs other checks' do
              is_expected.to eq expected_response
            end
          end
        end

        context 'when user is a direct member of a project in another namespace with access rules' do
          let_it_be(:other_root) { create(:group) }
          let_it_be(:other_subgroup) { create(:group, parent: other_root) }
          let_it_be(:other_project) { create(:project, group: other_root) }

          let(:ai_feature) { :explain_vulnerability }
          let(:root_namespace) { other_root }

          before_all do
            create(
              :ai_namespace_feature_access_rules,
              :duo_classic,
              root_namespace: other_root,
              through_namespace: other_subgroup
            )
            create(
              :gitlab_subscription_user_add_on_assignment,
              user: user,
              add_on_purchase: active_gitlab_purchase
            )
            other_project.add_developer(user)
          end

          context 'without Duo access in the project root' do
            let(:expected_allowed) { true }
            let(:expected_namespace_ids) { allowed_by_namespace_ids }
            let(:expected_enablement_type) { 'duo_pro' }

            it 'applies the default Duo namespace rules and checks the seat' do
              is_expected.to eq expected_response
            end
          end

          context 'with a Duo seat in the project root' do
            before_all do
              other_purchase = create(:gitlab_subscription_add_on_purchase, namespace: other_root,
                add_on: gitlab_add_on)
              create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: other_purchase)
            end

            it 'attributes usage to the project root and applies its access rules', :aggregate_failures do
              expect(::Ai::UserAuthorizer.for(user).governing_namespace(other_project)).to eq(other_root)
              expect(allowed_to_use.allowed?).to be(false)
              expect(allowed_to_use.namespace_ids).to eq([other_root.id])
              expect(allowed_to_use.enablement_type).to eq('dap_group_membership')
            end

            context 'when the project root also has the all eligible users rule' do
              before_all do
                create(:ai_namespace_feature_access_rules, :duo_classic, :default_rule, root_namespace: other_root)
              end

              it 'allows the user through the project root', :aggregate_failures do
                expect(allowed_to_use.allowed?).to be(true)
                expect(allowed_to_use.namespace_ids).to match_array([namespace.id, other_root.id])
              end
            end
          end
        end
      end

      context "when the user doesn't have a seat but the unit primitive has free access" do
        context "when the user doesn't belong to any namespaces with eligible plans" do
          let(:expected_allowed) { false }

          it { is_expected.to eq expected_response }
        end

        context "when the user belongs to groups with eligible plans" do
          let_it_be_with_reload(:group) do
            create(:group_with_plan, plan: :ultimate_plan, guests: user)
          end

          let_it_be_with_reload(:group_without_experiment_features_enabled) do
            create(:group_with_plan, plan: :ultimate_plan, guests: user)
          end

          # TODO: Change to use context 'with ai features enabled for group'
          # Issue: https://gitlab.com/gitlab-org/gitlab/-/issues/497781
          before do
            allow(Gitlab).to receive(:org_or_com?).and_return(true)
            stub_ee_application_setting(should_check_namespace_plan: true)
            stub_licensed_features(
              ai_features: true,
              glab_ask_git_command: true,
              generate_description: true
            )
            group.namespace_settings.reload.update!(experiment_features_enabled: true)
          end

          shared_examples 'checking available groups' do
            let(:expected_namespace_ids) { [group.id, group_without_experiment_features_enabled.id] }
            let(:expected_enablement_type) { 'tier' }

            it { is_expected.to eq expected_response }

            context 'when the feature is not GA' do
              let(:expected_namespace_ids) { [group.id] }
              let(:maturity) { :beta }

              it { is_expected.to eq expected_response }

              context "when none of the user groups have experiment features enabled" do
                let(:expected_allowed) { false }
                let(:expected_namespace_ids) { [] }
                let(:expected_enablement_type) { nil }

                before do
                  group.namespace_settings.update!(experiment_features_enabled: false)
                end

                it { is_expected.to eq expected_response }
              end
            end
          end

          it_behaves_like 'checking available groups'

          describe 'returning namespace ids that allow using a feature' do
            let(:expected_enablement_type) { 'tier' }
            let(:expected_namespace_ids) { [group.id, group_without_experiment_features_enabled.id] }

            it { is_expected.to eq expected_response }

            context 'when the feature is not GA' do
              let(:maturity) { :beta }
              let(:expected_namespace_ids) { [group.id] }

              it { is_expected.to eq expected_response }
            end
          end

          context 'when specifying a unit_primitive name' do
            let(:unit_primitive_name) { :my_unit_primitive }

            subject { user.allowed_to_use(ai_feature, unit_primitive_name: unit_primitive_name) }

            it_behaves_like 'checking available groups'
          end
        end
      end

      context 'when GitLab Credits access requires DAP namespace settings' do
        shared_examples 'DAP credits enforcement' do
          let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }

          let_it_be(:dap_namespace) { create(:group, developers: user) }
          let_it_be(:dap_credits_purchase) do
            add_on = GitlabSubscriptions::AddOn.find_or_create_by_name(:gitlab_credits)
            create(:gitlab_subscription_add_on_purchase, :active, add_on: add_on, namespace: dap_namespace)
          end

          context 'when duo_agent_platform is enabled on the namespace' do
            let(:expected_namespace_ids) { [dap_namespace.id] }
            let(:expected_enablement_type) { 'gitlab_credits' }

            before_all do
              create(:namespace_ai_settings, namespace: dap_namespace,
                feature_settings: { duo_agent_platform_enabled: true })
            end

            it { is_expected.to eq expected_response }
          end

          context 'when duo_agent_platform is disabled on the namespace' do
            let(:expected_allowed) { false }

            before_all do
              create(:namespace_ai_settings, namespace: dap_namespace,
                feature_settings: { duo_agent_platform_enabled: false })
            end

            it { is_expected.to eq expected_response }
          end

          context 'when the namespace has no ai_settings row' do
            let(:expected_namespace_ids) { [dap_namespace.id] }
            let(:expected_enablement_type) { 'gitlab_credits' }

            it { is_expected.to eq expected_response }
          end
        end

        context 'when the unit primitive is duo_agent_platform' do
          let(:ai_feature) { :duo_agent_platform }

          it_behaves_like 'DAP credits enforcement'
        end

        context 'when the unit primitive is duo_chat' do
          let(:ai_feature) { :duo_chat }

          it_behaves_like 'DAP credits enforcement'
        end

        context 'when the unit primitive is code_suggestions' do
          let(:ai_feature) { :code_suggestions }

          it_behaves_like 'DAP credits enforcement'

          %i[complete_code generate_code].each do |primitive|
            context "when the unit primitive is #{primitive}" do
              let(:unit_primitive_name) { primitive }

              subject { user.allowed_to_use(ai_feature, unit_primitive_name: unit_primitive_name) }

              it_behaves_like 'DAP credits enforcement'
            end
          end

          context 'when the Agent Platform is off and the flag is not enabled for the credits namespace' do
            let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }
            let(:expected_namespace_ids) { [dap_namespace.id] }
            let(:expected_enablement_type) { 'gitlab_credits' }

            let_it_be(:dap_namespace) { create(:group, developers: user) }
            let_it_be(:other_namespace) { create(:group) }
            let_it_be(:dap_credits_purchase) do
              add_on = GitlabSubscriptions::AddOn.find_or_create_by_name(:gitlab_credits)
              create(:gitlab_subscription_add_on_purchase, :active, add_on: add_on, namespace: dap_namespace)
            end

            before_all do
              create(:namespace_ai_settings, namespace: dap_namespace,
                feature_settings: { duo_agent_platform_enabled: false })
            end

            it 'keeps the old behaviour when the flag is off' do
              stub_feature_flags(code_suggestions_credits_require_duo_agent_platform: false)

              is_expected.to eq expected_response
            end

            it 'keeps the old behaviour when the flag is on for another namespace only' do
              stub_feature_flags(code_suggestions_credits_require_duo_agent_platform: other_namespace)

              is_expected.to eq expected_response
            end

            it 'denies when the flag is on for the credits namespace' do
              stub_feature_flags(code_suggestions_credits_require_duo_agent_platform: dap_namespace)

              is_expected.not_to be_allowed
            end
          end

          context 'when the user has GitLab Credits in two namespaces' do
            let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }

            let_it_be(:dap_off_namespace) { create(:group, developers: user) }
            let_it_be(:second_namespace) { create(:group, developers: user) }
            let_it_be_with_reload(:second_namespace_ai_settings) do
              create(:namespace_ai_settings, namespace: second_namespace,
                feature_settings: { duo_agent_platform_enabled: true })
            end

            before_all do
              add_on = GitlabSubscriptions::AddOn.find_or_create_by_name(:gitlab_credits)
              [dap_off_namespace, second_namespace].each do |namespace|
                create(:gitlab_subscription_add_on_purchase, :active, add_on: add_on, namespace: namespace)
              end
              create(:namespace_ai_settings, namespace: dap_off_namespace,
                feature_settings: { duo_agent_platform_enabled: false })
            end

            before do
              stub_feature_flags(code_suggestions_credits_require_duo_agent_platform: dap_off_namespace)
            end

            it 'allows when the Agent Platform is on in one of them' do
              is_expected.to be_allowed
            end

            it 'denies when the Agent Platform is off in both and the flag is on for one of them' do
              second_namespace_ai_settings.update!(feature_settings: { duo_agent_platform_enabled: false })

              is_expected.not_to be_allowed
            end
          end
        end

        context 'when accessed via the classic chat feature name (:chat with unit_primitive_name: :duo_chat)' do
          let(:ai_feature) { :chat }
          let(:unit_primitive_name) { :duo_chat }
          let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }

          let_it_be(:dap_namespace) { create(:group, developers: user) }
          let_it_be(:dap_credits_purchase) do
            add_on = GitlabSubscriptions::AddOn.find_or_create_by_name(:gitlab_credits)
            create(:gitlab_subscription_add_on_purchase, :active, add_on: add_on, namespace: dap_namespace)
          end

          subject { user.allowed_to_use(ai_feature, unit_primitive_name: unit_primitive_name) }

          context 'when duo_agent_platform is enabled on the namespace' do
            let(:expected_allowed) { false }

            before_all do
              create(:namespace_ai_settings, namespace: dap_namespace,
                feature_settings: { duo_agent_platform_enabled: true })
            end

            it 'denies access — classic chat is never available via credits' do
              is_expected.to eq expected_response
            end
          end
        end
      end
    end

    context 'when on Self managed instance' do
      using RSpec::Parameterized::TableSyntax

      let(:namespace) { nil }

      let_it_be_with_reload(:active_gitlab_purchase) do
        create(:gitlab_subscription_add_on_purchase, :self_managed, add_on: gitlab_add_on)
      end

      include_examples 'checking assigned seats' do
        let(:allowed_by_namespace_ids) { [] }

        before do
          # AddOnPurchase.for_user scope (used for Duo Core)
          # returns nil in SM instances if add-on
          # purchases are associated with namespaces
          active_gitlab_purchase.update!(namespace: nil)
          Ai::Setting.for_organization(user.organization).update!(duo_core_features_enabled: duo_core_features_enabled)
        end

        context 'when namespace access rules are in place' do
          let_it_be(:user) { create(:user) }
          let_it_be_with_refind(:ns) { create(:group) }

          let(:ai_feature) { :explain_vulnerability }

          before_all do
            create(:ai_instance_accessible_entity_rules, :duo_classic, through_namespace: ns)
            create(
              :gitlab_subscription_user_add_on_assignment,
              user: user,
              add_on_purchase: active_gitlab_purchase
            )
          end

          context 'when user has no group that would grant them access' do
            let(:expected_allowed) { false }
            let(:expected_enablement_type) { 'dap_group_membership' }

            it 'is not allowed and does not perform seat checks' do
              is_expected.to eq expected_response
            end
          end

          context 'when user has a namespace that would grant them access' do
            before_all do
              ns.add_guest(user)
            end

            let(:expected_allowed) { true }
            let(:expected_namespace_ids) { allowed_by_namespace_ids }
            let(:expected_enablement_type) { 'duo_pro' }

            it 'still performs seat checks' do
              is_expected.to eq expected_response
            end
          end

          context 'when the rule is on a subgroup' do
            let_it_be(:subgroup) { create(:group, parent: ns) }
            let_it_be(:child) { create(:group, parent: subgroup) }

            before_all do
              ::Ai::FeatureAccessRule.delete_all
              create(:ai_instance_accessible_entity_rules, :duo_classic, through_namespace: subgroup)
            end

            context 'when user is a direct member of the subgroup' do
              before_all do
                subgroup.add_guest(user)
              end

              let(:expected_allowed) { true }
              let(:expected_namespace_ids) { allowed_by_namespace_ids }
              let(:expected_enablement_type) { 'duo_pro' }

              it 'is allowed' do
                is_expected.to eq expected_response
              end
            end

            context 'when user is a member of the parent group only' do
              before_all do
                ns.add_guest(user)
              end

              let(:expected_allowed) { false }
              let(:expected_enablement_type) { 'dap_group_membership' }

              it 'is not allowed' do
                is_expected.to eq expected_response
              end
            end

            context 'when user is a member of a child group only' do
              before_all do
                child.add_guest(user)
              end

              let(:expected_allowed) { false }
              let(:expected_enablement_type) { 'dap_group_membership' }

              it 'is not allowed' do
                is_expected.to eq expected_response
              end
            end
          end

          context 'when the rule is on a subgroup for duo_agent_platform' do
            let_it_be(:subgroup) { create(:group, parent: ns) }
            let_it_be(:child) { create(:group, parent: subgroup) }

            let(:ai_feature) { :duo_agent_platform }

            before_all do
              ::Ai::FeatureAccessRule.delete_all
              create(:ai_instance_accessible_entity_rules, :duo_agent_platform, through_namespace: subgroup)
            end

            context 'when user is a direct member of the subgroup' do
              before_all do
                subgroup.add_guest(user)
              end

              let(:expected_allowed) { true }
              let(:expected_namespace_ids) { allowed_by_namespace_ids }
              let(:expected_enablement_type) { 'duo_pro' }

              it 'is allowed' do
                is_expected.to eq expected_response
              end
            end

            context 'when user is a member of the parent group only' do
              before_all do
                ns.add_guest(user)
              end

              let(:expected_allowed) { false }
              let(:expected_enablement_type) { 'dap_group_membership' }

              it 'is not allowed' do
                is_expected.to eq expected_response
              end
            end

            context 'when user is a member of a child group only' do
              before_all do
                child.add_guest(user)
              end

              let(:expected_allowed) { false }
              let(:expected_enablement_type) { 'dap_group_membership' }

              it 'is not allowed' do
                is_expected.to eq expected_response
              end
            end
          end
        end
      end

      context 'when GitLab Credits access requires DAP instance settings' do
        shared_examples 'SM DAP credits enforcement' do
          let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }

          let_it_be(:dap_credits_purchase) do
            create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: nil)
          end

          context 'when duo_agent_platform is enabled at the instance level' do
            let(:expected_allowed) { true }
            let(:expected_enablement_type) { 'gitlab_credits' }
            let(:expected_namespace_ids) { [] }

            it { is_expected.to eq expected_response }
          end

          context 'when duo_agent_platform is disabled at the instance level' do
            let(:expected_allowed) { false }

            before do
              Ai::Setting.for_organization(user.organization).update!(duo_agent_platform_enabled: false)
            end

            it { is_expected.to eq expected_response }
          end

          context 'when there are no credits purchases' do
            let(:expected_allowed) { false }

            before do
              dap_credits_purchase.destroy!
            end

            it { is_expected.to eq expected_response }
          end
        end

        context 'when the unit primitive is duo_agent_platform' do
          let(:ai_feature) { :duo_agent_platform }

          it_behaves_like 'SM DAP credits enforcement'
        end

        context 'when the unit primitive is duo_chat' do
          let(:ai_feature) { :duo_chat }

          it_behaves_like 'SM DAP credits enforcement'
        end

        context 'when the unit primitive is code_suggestions' do
          let(:ai_feature) { :code_suggestions }

          it_behaves_like 'SM DAP credits enforcement'

          %i[complete_code generate_code].each do |primitive|
            context "when the unit primitive is #{primitive}" do
              let(:unit_primitive_name) { primitive }

              subject { user.allowed_to_use(ai_feature, unit_primitive_name: unit_primitive_name) }

              it_behaves_like 'SM DAP credits enforcement'
            end
          end

          context 'when the code_suggestions_credits_require_duo_agent_platform flag is disabled' do
            let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }
            let(:expected_allowed) { true }
            let(:expected_enablement_type) { 'gitlab_credits' }
            let(:expected_namespace_ids) { [] }

            let_it_be(:dap_credits_purchase) do
              create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: nil)
            end

            before do
              Ai::Setting.for_organization(user.organization).update!(duo_agent_platform_enabled: false)
              stub_feature_flags(code_suggestions_credits_require_duo_agent_platform: false)
            end

            it { is_expected.to eq expected_response }
          end
        end

        context 'when accessed via the classic chat feature name (:chat with unit_primitive_name: :duo_chat)' do
          let(:ai_feature) { :chat }
          let(:unit_primitive_name) { :duo_chat }
          let(:unit_primitive_add_ons) { %w[duo_pro gitlab_credits] }
          let(:expected_allowed) { false }

          let_it_be(:dap_credits_purchase) do
            create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: nil)
          end

          subject { user.allowed_to_use(ai_feature, unit_primitive_name: unit_primitive_name) }

          it 'denies access — classic chat is never available via credits' do
            is_expected.to eq expected_response
          end
        end
      end

      context "when the user doesn't have a seat but the unit_primitive has free access" do
        shared_examples 'when checking licensed features' do
          where(:licensed_feature_available, :free_access, :expected_allowed) do
            true  | true  | true
            true  | false | false
            false | true  | false
          end

          with_them do
            before do
              stub_licensed_features(licensed_feature => licensed_feature_available)
            end

            it { is_expected.to eq expected_response }
          end
        end

        it_behaves_like 'when checking licensed features'

        context 'when specifying a unit primitive name' do
          let(:unit_primitive_name) { :my_unit_primitive_name }

          before do
            stub_licensed_features(licensed_feature => true)
          end

          subject { user.allowed_to_use(ai_feature, unit_primitive_name: unit_primitive_name) }

          it { is_expected.to eq expected_response }
        end

        context 'when specifying a licensed feature name' do
          it_behaves_like 'when checking licensed features' do
            let(:licensed_feature) { :generate_commit_message }

            subject(:allowed_to_use) { user.allowed_to_use(ai_feature, licensed_feature: licensed_feature) }
          end
        end
      end
    end

    context 'when feature_setting is provided' do
      let_it_be(:self_hosted_model) do
        create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
      end

      let_it_be(:feature_setting) do
        create(:ai_feature_setting, feature: :duo_chat, self_hosted_model: self_hosted_model)
      end

      let(:self_hosted_unit_primitive) do
        build(:cloud_connector_unit_primitive, name: :self_hosted_models, add_ons: unit_primitive_add_ons)
      end

      subject(:allowed_to_use) do
        user.allowed_to_use(ai_feature, unit_primitive_name: :invalid_unit_primitive, feature_setting: feature_setting)
      end

      context 'for self-hosted classic feature setting' do
        before do
          stub_licensed_features(licensed_feature => true)
          allow(self_hosted_unit_primitive).to receive(:cut_off_date).and_return(
            free_access ? nil : (Time.current - 1.month)
          )
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name).with(:self_hosted_models)
            .and_return(self_hosted_unit_primitive)
        end

        it 'uses self_hosted_models unit primitive' do
          expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name).with(:self_hosted_models)
            .and_return(self_hosted_unit_primitive)

          allowed_to_use
        end

        it { is_expected.to eq expected_response }
      end

      context 'for self-hosted DAP feature setting' do
        shared_examples 'resolves DAP self-hosted via feature setting' do
          let(:expected_allowed) { true }
          let(:expected_enablement_type) { 'self_hosted_usage_billing' }

          it 'short-circuits via check_dap_self_hosted_feature without looking up a unit primitive' do
            expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).not_to receive(:find_by_name)

            allowed_to_use
          end

          it { is_expected.to eq expected_response }
        end

        context 'when feature is duo_agent_platform' do
          let_it_be(:feature_setting) do
            create(:ai_feature_setting, feature: :duo_agent_platform, self_hosted_model: self_hosted_model)
          end

          it_behaves_like 'resolves DAP self-hosted via feature setting'
        end

        context 'when feature is duo_agent_platform_agentic_chat' do
          let_it_be(:feature_setting) do
            create(:ai_feature_setting, feature: :duo_agent_platform_agentic_chat, self_hosted_model: self_hosted_model)
          end

          it_behaves_like 'resolves DAP self-hosted via feature setting'
        end

        context 'when feature is duo_developer' do
          let_it_be(:feature_setting) do
            create(:ai_feature_setting, feature: :duo_developer, self_hosted_model: self_hosted_model)
          end

          it_behaves_like 'resolves DAP self-hosted via feature setting'
        end

        context 'when verifying no user assignment required for self-hosted DAP' do
          let(:self_hosted_unit_primitive) do
            build(:cloud_connector_unit_primitive, name: :self_hosted_models, add_ons: %w[duo_pro])
          end

          before do
            allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
              .and_call_original
          end

          it 'can check DAP feature setting' do
            result = user.allowed_to_use(ai_feature, feature_setting: feature_setting)
            expect(result).to be_a(described_class::Response)
          end
        end
      end
    end

    context 'when testing get_self_hosted_unit_primitive_name coverage' do
      let_it_be(:self_hosted_model) do
        create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
      end

      let(:ai_feature) { :code_generations }
      let(:maturity) { :ga }
      let(:free_access) { true }
      let(:unit_primitive_add_ons) { %w[duo_pro] }
      let(:unit_primitive) do
        build(:cloud_connector_unit_primitive, name: :code_generations, add_ons: unit_primitive_add_ons)
      end

      before do
        stub_const("Gitlab::Llm::Utils::AiFeaturesCatalogue::LIST", { ai_feature => { maturity: maturity } })
        allow(unit_primitive).to receive(:cut_off_date).and_return(free_access ? nil : (Time.current - 1.month))
      end

      shared_examples 'feature settings with unit primitive lookup' do
        let_it_be(:feature_settings) do
          feature_names.map do |feature_name|
            create(:ai_feature_setting, feature: feature_name, self_hosted_model: self_hosted_model)
          end
        end

        before do
          stub_licensed_features(ai_features: true)
          allow(resolved_unit_primitive).to receive(:cut_off_date).and_return(nil)
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(expected_unit_primitive_name)
            .and_return(resolved_unit_primitive)
        end

        it 'looks up the expected unit primitive for each feature setting' do
          feature_settings.each do |feature_setting|
            expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
              .with(expected_unit_primitive_name)
              .and_return(resolved_unit_primitive)

            user.allowed_to_use(ai_feature, unit_primitive_name: :invalid, feature_setting: feature_setting)
          end
        end

        it 'returns the expected response for each feature setting' do
          feature_settings.each do |feature_setting|
            expect(user.allowed_to_use(ai_feature, unit_primitive_name: :invalid, feature_setting: feature_setting))
              .to eq expected_response
          end
        end
      end

      shared_examples 'feature settings with early return' do
        let_it_be(:feature_settings) do
          feature_names.map do |feature_name|
            create(:ai_feature_setting, feature: feature_name, self_hosted_model: self_hosted_model)
          end
        end

        before do
          stub_licensed_features(ai_features: true)
        end

        it 'short-circuits without looking up a unit primitive for each feature setting' do
          expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).not_to receive(:find_by_name)

          feature_settings.each do |feature_setting|
            user.allowed_to_use(ai_feature, unit_primitive_name: :invalid, feature_setting: feature_setting)
          end
        end

        it 'returns the expected response for each feature setting' do
          feature_settings.each do |feature_setting|
            expect(user.allowed_to_use(ai_feature, unit_primitive_name: :invalid, feature_setting: feature_setting))
              .to eq expected_response
          end
        end
      end

      context 'when feature_setting is nil' do
        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { [] }

        subject(:allowed_to_use) do
          user.allowed_to_use(ai_feature, unit_primitive_name: ai_feature, feature_setting: nil)
        end

        before do
          stub_licensed_features(ai_features: true)
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(ai_feature)
            .and_return(unit_primitive)
        end

        it 'uses the provided unit_primitive_name' do
          expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(ai_feature)
            .and_return(unit_primitive)

          allowed_to_use
        end

        it { is_expected.to eq expected_response }
      end

      context 'when feature_setting exists but is not self-hosted' do
        let_it_be(:non_self_hosted_feature_setting) do
          build(:ai_feature_setting, feature: :code_generations, self_hosted_model: nil)
        end

        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { [] }

        subject(:allowed_to_use) do
          user.allowed_to_use(ai_feature, unit_primitive_name: ai_feature,
            feature_setting: non_self_hosted_feature_setting)
        end

        before do
          stub_licensed_features(ai_features: true)
          allow(non_self_hosted_feature_setting).to receive(:self_hosted?).and_return(false)
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(ai_feature)
            .and_return(unit_primitive)
        end

        it 'uses the provided unit_primitive_name instead of self-hosted override' do
          expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(ai_feature)
            .and_return(unit_primitive)

          allowed_to_use
        end

        it { is_expected.to eq expected_response }
      end

      context 'when feature_setting is self-hosted but feature is not DAP' do
        let_it_be(:non_dap_feature_setting) do
          create(:ai_feature_setting, feature: :duo_chat, self_hosted_model: self_hosted_model)
        end

        let(:self_hosted_unit_primitive) do
          build(:cloud_connector_unit_primitive, name: :self_hosted_models, add_ons: %w[duo_pro])
        end

        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { [] }

        subject(:allowed_to_use) do
          user.allowed_to_use(ai_feature, unit_primitive_name: :invalid, feature_setting: non_dap_feature_setting)
        end

        before do
          stub_licensed_features(ai_features: true)
          allow(self_hosted_unit_primitive).to receive(:cut_off_date).and_return(nil)
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(:self_hosted_models)
            .and_return(self_hosted_unit_primitive)
        end

        it 'returns :self_hosted_models for non-DAP self-hosted features' do
          expect(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(:self_hosted_models)
            .and_return(self_hosted_unit_primitive)

          allowed_to_use
        end

        it { is_expected.to eq expected_response }
      end

      context 'when feature_setting is self-hosted DAP' do
        let_it_be(:feature_names) do
          [
            :duo_agent_platform,
            :duo_agent_platform_agentic_chat,
            :duo_developer,
            :recommend_reviewers_assign,
            :vulnerability_context_flow,
            :risk_assessment
          ]
        end

        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { [] }
        let(:expected_enablement_type) { 'self_hosted_usage_billing' }

        it_behaves_like 'feature settings with early return'
      end

      context 'when feature_setting is self-hosted Code Suggestions' do
        let_it_be(:feature_names) do
          [:code_generations, :code_completions]
        end

        let(:expected_allowed) { true }
        let(:expected_namespace_ids) { [] }
        let(:expected_enablement_type) { 'self_hosted_usage_billing' }

        # Code Suggestion feature are considered DAP feature for online cloud licenses
        # See https://gitlab.com/gitlab-org/gitlab/-/issues/593893#note_3214359210 for more details
        context 'when cloud license is offline' do
          let(:license_double) do
            instance_double(License, offline_cloud_license?: true, online_cloud_license?: false)
          end

          let(:expected_unit_primitive_name) { :self_hosted_models }
          let(:expected_enablement_type) { nil }
          let(:resolved_unit_primitive) do
            build(:cloud_connector_unit_primitive, name: :self_hosted_models, add_ons: %w[duo_pro])
          end

          before do
            allow(license_double).to receive(:feature_available?).with(:amazon_q).and_return(false)
            allow(License).to receive(:current).and_return(license_double)
          end

          it_behaves_like 'feature settings with unit primitive lookup'
        end

        context 'when cloud license is online' do
          let(:license_double) do
            instance_double(License, offline_cloud_license?: false, online_cloud_license?: true)
          end

          let(:expected_enablement_type) { 'self_hosted_usage_billing' }

          before do
            allow(license_double).to receive(:feature_available?).with(:amazon_q).and_return(false)
            allow(License).to receive(:current).and_return(license_double)
          end

          it_behaves_like 'feature settings with early return'
        end
      end
    end

    context 'when testing self-hosted DAP without user assignment' do
      let(:ai_feature) { :duo_agent_platform }

      let_it_be(:self_hosted_model) do
        create(:ai_self_hosted_model, model: :claude_3, identifier: 'claude-3-7-sonnet-20250219')
      end

      let_it_be(:dap_feature_setting) do
        create(:ai_feature_setting, feature: :duo_agent_platform, self_hosted_model: self_hosted_model)
      end

      let_it_be(:dap_add_on) { create(:gitlab_subscription_add_on, :self_hosted_dap) }
      let_it_be(:dap_purchase) do
        create(:gitlab_subscription_add_on_purchase, :self_managed,
          add_on: dap_add_on,
          namespace: nil,
          expires_on: 1.year.from_now,
          quantity: 10)
      end

      before do
        stub_licensed_features(ai_features: true)
      end

      it 'allows access to DAP without user assignment check' do
        result = user.allowed_to_use(ai_feature, feature_setting: dap_feature_setting)
        expect(result).to be_a(described_class::Response)
        expect(result.allowed?).to be(true)
        expect(result.enablement_type).to eq('self_hosted_usage_billing')
      end

      it 'identifies duo_agent_platform as DAP feature' do
        result = user.allowed_to_use(ai_feature, feature_setting: dap_feature_setting)
        expect(result).to be_a(described_class::Response)
      end

      # rubocop:disable RSpec/MultipleMemoizedHelpers -- we need these variables
      # Hit the branch where feature_setting is not a DAP feature
      context 'with non-DAP self-hosted feature' do
        let_it_be(:non_dap_feature_setting) do
          create(:ai_feature_setting, feature: :code_generations, self_hosted_model: self_hosted_model)
        end

        let(:regular_unit_primitive) do
          build(:cloud_connector_unit_primitive, name: :self_hosted_models, add_ons: %w[duo_pro])
        end

        before do
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(:self_hosted_models)
            .and_return(regular_unit_primitive)
          allow(regular_unit_primitive).to receive(:cut_off_date).and_return(nil)
        end

        it 'uses self_hosted_models for non-DAP features' do
          result = user.allowed_to_use(:code_generations, feature_setting: non_dap_feature_setting)
          expect(result).to be_a(described_class::Response)
        end
      end

      context 'when user is not assigned to non-DAP add-on' do
        let_it_be(:secrets_manager_add_on) do
          create(:gitlab_subscription_add_on, :secrets_manager)
        end

        let_it_be(:secrets_manager_purchase) do
          create(:gitlab_subscription_add_on_purchase, :self_managed,
            add_on: secrets_manager_add_on,
            namespace: nil,
            expires_on: 1.year.from_now)
        end

        let(:secrets_manager_unit_primitive) do
          build(:cloud_connector_unit_primitive,
            name: :secrets_manager_feature,
            add_ons: %w[secrets_manager])
        end

        before do
          allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .with(:secrets_manager_feature)
            .and_return(secrets_manager_unit_primitive)
          allow(secrets_manager_unit_primitive).to receive(:cut_off_date).and_return(nil)
        end

        it 'denies access to non-DAP add-on without user assignment' do
          result = user.allowed_to_use(:secrets_manager_feature, unit_primitive_name: :secrets_manager_feature)
          expect(result.allowed?).to be(false)
        end
      end
      # rubocop:enable RSpec/MultipleMemoizedHelpers
    end

    context 'when unit_primitive data is missing' do
      let(:expected_allowed) { false }
      let(:unit_primitive) { nil }

      it { is_expected.to eq expected_response }
    end

    context 'with the DAP identity verification gate', :saas do
      let_it_be_with_reload(:dap_user) { create(:user) }
      let_it_be_with_reload(:trial_group) do
        create(:group_with_plan, :public, plan: :ultimate_trial_plan, developers: dap_user)
      end

      let(:identity_verified) { false }

      before do
        # Exemptions (paid namespace, enterprise, etc.) live in #identity_verified?,
        # covered in identity_verifiable_spec.rb; stub it to test the gate alone.
        allow(dap_user).to receive(:identity_verified?).and_return(identity_verified)
      end

      describe '#apply_identity_verification_gate' do
        def gate(response, feature: :duo_agent_platform)
          dap_user.send(:apply_identity_verification_gate, response, feature, trial_group)
        end

        def response_for(enablement_type, allowed: true)
          described_class::Response.new(
            allowed?: allowed, namespace_ids: [trial_group.id],
            enablement_type: enablement_type, authorized_by_duo_core: false
          )
        end

        it 'denies UNPAID (duo_core / tier) access when verification is required', :aggregate_failures do
          expect(gate(response_for('duo_core')).allowed?).to be false
          expect(gate(response_for('tier')).allowed?).to be false
        end

        it 'allows PAID access (add-ons, credits) even when verification would be required', :aggregate_failures do
          %w[duo_pro duo_enterprise gitlab_credits].each do |paid|
            expect(gate(response_for(paid)).allowed?).to be true
          end
        end

        it 'does not gate unpaid access for a non-DAP feature' do
          expect(gate(response_for('duo_core'), feature: :duo_chat).allowed?).to be true
        end

        it 'passes an already-denied response through unchanged' do
          expect(gate(response_for('duo_core', allowed: false)).allowed?).to be false
        end
      end
    end
  end

  context 'when amazon q integration is connected with duo_enterprise addon' do
    subject { user.allowed_to_use(ai_feature) }

    let_it_be(:gitlab_subscription_user_add_on_assignment) do
      duo_pro_purchase = create(:gitlab_subscription_add_on_purchase, :self_managed, :duo_enterprise)
      create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: duo_pro_purchase)
    end

    using RSpec::Parameterized::TableSyntax

    where(:amazon_q_connected, :ai_feature, :expected_enablement_type) do
      false | :duo_chat | 'duo_enterprise'
      true | :review_merge_request | 'duo_enterprise'
      true | :summarize_new_merge_request | 'duo_enterprise'
      true | :generate_description | 'duo_enterprise'
    end

    with_them do
      before do
        stub_current_organization(user.organization)
        Ai::Setting.for_organization(user.organization).update!(amazon_q_ready: amazon_q_connected)
        stub_licensed_features(amazon_q: true)
      end

      it 'checks whether the feature is available in Amazon Q' do
        is_expected.to eq(expected_response)
      end
    end
  end

  context 'when amazon q integration is connected with amazon_q addon' do
    subject { user.allowed_to_use(ai_feature) }

    let_it_be(:amazon_q_unit_primitive) do
      build(:cloud_connector_unit_primitive,
        name: 'amazon_q_integration',
        cut_off_date: Time.current - 1.month,
        add_ons: build_list(:cloud_connector_add_on, 1, name: 'duo_amazon_q')
      )
    end

    let_it_be(:gitlab_subscription_add_on_purchase) do
      create(:gitlab_subscription_add_on_purchase, :self_managed, :duo_amazon_q)
    end

    using RSpec::Parameterized::TableSyntax

    where(:amazon_q_connected, :ai_feature, :expected_enablement_type) do
      true  | :duo_chat | 'duo_amazon_q'
      true  | :code_suggestions | 'duo_amazon_q'
      true  | :troubleshoot_job | 'duo_amazon_q'
      true  | :explain_vulnerability | 'duo_amazon_q'
      true  | :glab_ask_git_command | 'duo_amazon_q'
      true  | :resolve_vulnerability | 'duo_amazon_q'
      true  | :summarize_comments | 'duo_amazon_q'
      true  | :generate_commit_message | 'duo_amazon_q'
      true  | :generate_description | 'duo_amazon_q'
      true  | :summarize_review | 'duo_amazon_q'
      true  | :summarize_new_merge_request | 'duo_amazon_q'
    end

    with_them do
      before do
        stub_current_organization(user.organization)
        Ai::Setting.for_organization(user.organization).update!(amazon_q_ready: amazon_q_connected)
        stub_licensed_features(amazon_q: true)

        allow(Gitlab::CloudConnector::DataModel::UnitPrimitive).to receive(:find_by_name)
            .and_return(amazon_q_unit_primitive)
      end

      it 'checks whether the feature is available in Amazon Q' do
        is_expected.to eq(expected_response)
      end
    end

    context 'when user is a composite identity service account', :request_store do
      let_it_be(:scoped_user) { create(:user) }
      let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      before do
        ::Gitlab::Auth::Identity.new(service_account).link!(scoped_user)
      end

      it 'delegates to the scoped human user' do
        scoped_response = described_class::Response.new(
          allowed?: true, namespace_ids: [], authorized_by_duo_core: false
        )
        allow(::Ai::UserAuthorizer.for(scoped_user)).to receive(:duo_entitlement).and_return(scoped_response)

        expect(service_account.allowed_to_use(:chat)).to eq(scoped_response)
      end
    end

    context 'when user is a composite identity service account without a linked identity', :request_store do
      let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      it 'does not delegate and evaluates normally' do
        expect(service_account.allowed_to_use(:chat).allowed?).to be(false)
      end
    end

    context 'when user is a regular service account without composite identity enforced' do
      let_it_be(:service_account) { create(:user, :service_account) }

      it 'does not delegate and evaluates normally' do
        expect(service_account.allowed_to_use(:chat).allowed?).to be(false)
      end
    end

    context 'when called again in the same request', :request_store do
      let_it_be(:group) { create(:group) }

      it 'answers the same arguments without new queries', :aggregate_failures do
        first = user.allowed_to_use(:chat, root_namespace: group)

        expect { user.allowed_to_use(:chat, root_namespace: group) }.to match_query_count(0)
        expect(user.allowed_to_use(:chat, root_namespace: group)).to eq(first)
      end

      it 'does not reuse the answer for other arguments' do
        user.allowed_to_use(:chat, root_namespace: group)

        expect { user.allowed_to_use(:chat) }.not_to match_query_count(0)
      end
    end
  end

  describe '#allowed_to_use?' do
    let(:ai_feature) { :my_feature }

    subject { user.allowed_to_use?(ai_feature, unit_primitive_name: :duo_chat, licensed_feature: :ai_features) }

    it 'delegates to Ai::UserAuthorizer' do
      expect_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        expect(authorizer).to receive(:allowed_to_use?)
          .with(ai_feature, unit_primitive_name: :duo_chat, licensed_feature: :ai_features)
          .and_return(true)
      end

      is_expected.to be(true)
    end
  end
end
