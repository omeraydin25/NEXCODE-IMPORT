# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Groups::SettingsHelper, feature_category: :groups_and_projects do
  include I18nHelper

  include_context 'with mocked Foundational Chat Agents'

  let(:namespace_settings) do
    build(:namespace_settings, unique_project_download_limit: 1,
      unique_project_download_limit_interval_in_seconds: 2,
      unique_project_download_limit_allowlist: %w[username1 username2],
      unique_project_download_limit_alertlist: [3, 4],
      auto_ban_user_on_excessive_projects_download: true)
  end

  let(:ai_settings) do
    build(:namespace_ai_settings, duo_workflow_mcp_enabled: true)
  end

  let(:foundational_agents_status_records) do
    [build(:namespace_foundational_agent_statuses, reference: foundational_chat_agent_1_ref)]
  end

  let(:group) do
    build(
      :group,
      namespace_settings: namespace_settings,
      ai_settings: ai_settings, id: 7,
      foundational_agents_status_records: foundational_agents_status_records
    )
  end

  let(:subgroup1) { build_stubbed(:group, parent: group) }
  let(:subgroup2) { build_stubbed(:group, parent: group) }

  let(:current_user) { build(:user) }

  before do
    helper.instance_variable_set(:@group, group)
    allow(helper).to receive(:current_user).and_return(current_user)
    allow(helper).to receive(:instance_variable_get).with(:@current_user).and_return(current_user)
    allow(::GitlabSubscriptions::AddOnPurchase)
      .to receive_message_chain(:for_self_managed, :for_duo_pro_or_duo_enterprise, :active, :first)
  end

  describe '.unique_project_download_limit_settings_data', feature_category: :insider_threat do
    subject { helper.unique_project_download_limit_settings_data }

    it 'returns the expected data' do
      is_expected.to eq({ group_full_path: group.full_path,
                          max_number_of_repository_downloads: 1,
                          max_number_of_repository_downloads_within_time_period: 2,
                          git_rate_limit_users_allowlist: %w[username1 username2],
                          git_rate_limit_users_alertlist: [3, 4],
                          auto_ban_user_on_excessive_projects_download: 'true' })
    end
  end

  describe '#group_ai_general_settings_helper_data' do
    subject(:group_ai_general_settings_helper_data) { helper.group_ai_general_settings_helper_data }

    before do
      allow(helper).to receive(:group_ai_settings_helper_data).and_return({ base_data: 'data' })
    end

    it 'returns the expected data' do
      expect(group_ai_general_settings_helper_data).to include(
        on_general_settings_page: 'true',
        redirect_path: edit_group_path(group),
        base_data: 'data'
      )
    end
  end

  describe '#group_ai_configuration_settings_helper_data' do
    subject(:group_ai_configuration_settings_helper_data) { helper.group_ai_configuration_settings_helper_data }

    before do
      allow(helper).to receive(:group_ai_settings_helper_data).and_return({ base_data: 'data' })
    end

    it 'returns the expected data' do
      expect(group_ai_configuration_settings_helper_data).to include(
        on_general_settings_page: 'false',
        redirect_path: group_settings_gitlab_duo_path(group),
        auto_model_routing_enabled: '',
        base_data: 'data'
      )
    end

    context 'when the auto model routing setting is saved' do
      before do
        group.ai_settings.auto_model_routing_enabled = false
      end

      it 'returns the saved value' do
        expect(group_ai_configuration_settings_helper_data).to include(auto_model_routing_enabled: 'false')
      end
    end
  end

  describe 'group_ai_settings_helper_data' do
    subject(:settings) { helper.group_ai_settings_helper_data }

    let(:root_ancestor) { group }
    let(:test_workflows) do
      [
        {
          foundational_flow_reference: 'test_flow/v1',
          display_name: s_('FoundationalFlow|Test Flow'),
          description: s_('FoundationalFlow|Test Description'),
          feature_maturity: 'ga'
        },
        {
          foundational_flow_reference: 'beta_flow/v1',
          display_name: s_('FoundationalFlow|Beta Flow'),
          description: s_('FoundationalFlow|Beta Flow Description'),
          feature_maturity: 'beta'
        }
      ]
    end

    let(:test_description_html) { 'Test Description' }

    let(:subgroup1) { build_stubbed(:group, parent: group) }
    let(:subgroup2) { build_stubbed(:group, parent: group) }

    let(:namespace_access_rules_mock) do
      {
        subgroup1.id => [
          build_stubbed(
            :ai_namespace_feature_access_rules,
            through_namespace: subgroup1,
            root_namespace: group,
            accessible_entity: 'duo_classic'
          ),
          build_stubbed(
            :ai_namespace_feature_access_rules,
            through_namespace: subgroup1,
            root_namespace: group,
            accessible_entity: 'duo_agent_platform'
          )
        ],
        subgroup2.id => [
          build_stubbed(
            :ai_namespace_feature_access_rules,
            through_namespace: subgroup2,
            root_namespace: group,
            accessible_entity: 'duo_classic'
          )
        ]
      }
    end

    let(:namespace_access_rules_result) do
      [
        {
          through_namespace: {
            id: subgroup1.id,
            name: subgroup1.name,
            full_path: subgroup1.full_path
          },
          features: %w[duo_classic duo_agent_platform]
        }, {
          through_namespace: {
            id: subgroup2.id,
            name: subgroup2.name,
            full_path: subgroup2.full_path
          },
          features: %w[duo_classic]
        }
      ]
    end

    before do
      allow(current_user).to receive_messages(can_admin_all_resources?: false)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(current_user, :update_duo_workflow_setting, group).and_return(true)
      allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(current_user).and_return(true)
      stub_saas_features(gitlab_com_subscriptions: true)
      stub_licensed_features(ai_features: true, ai_catalog: true)

      allow(Ai::NamespaceFeatureAccessRule).to receive(:by_root_namespace_group_by_through_namespace)
        .and_return namespace_access_rules_mock

      allow(::Ai::Catalog::FoundationalFlow).to receive(:fixed_items).and_return(test_workflows)

      allow(group.root_ancestor).to receive(:has_active_add_on_purchase?).with([:duo_enterprise]).and_return(false)
      allow(group.root_ancestor).to receive(:consented_to?).with(:code_review_flow_dap_routing).and_return(false)

      # Clear the internal cache to avoid different behavior when using finder methods.
      ::Ai::Catalog::FoundationalFlow.send(:storage).clear

      if ::Ai::Catalog::FoundationalFlow.instance_variable_defined?(:@raw_items)
        ::Ai::Catalog::FoundationalFlow.remove_instance_variable(:@raw_items)
      end
    end

    after do
      # Clear the internal cache to make sure mocked definitions don't leak to other tests.
      ::Ai::Catalog::FoundationalFlow.send(:storage).clear

      if ::Ai::Catalog::FoundationalFlow.instance_variable_defined?(:@raw_items)
        ::Ai::Catalog::FoundationalFlow.remove_instance_variable(:@raw_items)
      end
    end

    it 'returns the expected data' do
      is_expected.to eq(
        {
          duo_availability_cascading_settings: "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_availability: group.namespace_settings.duo_availability.to_s,
          duo_remote_flows_cascading_settings: "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_remote_flows_availability: group.namespace_settings.duo_remote_flows_availability.to_s,
          duo_foundational_flows_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_foundational_flows_availability: group.namespace_settings.duo_foundational_flows_availability.to_s,
          duo_scheduled_triggers_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_scheduled_triggers_availability: group.namespace_settings.duo_scheduled_triggers_availability.to_s,
          duo_code_suggestions_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_code_suggestions_availability: group.namespace_settings.duo_code_suggestions_availability.to_s,
          duo_custom_agents_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_custom_agents_availability: group.namespace_settings.duo_custom_agents_availability.to_s,
          duo_custom_flows_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_custom_flows_availability: group.namespace_settings.duo_custom_flows_availability.to_s,
          duo_external_agents_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_external_agents_availability: group.namespace_settings.duo_external_agents_availability.to_s,
          tool_approval_for_session_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          tool_approval_for_session_availability: group.namespace_settings.tool_approval_for_session_availability.to_s,
          duo_auto_mode_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_auto_mode_availability: group.namespace_settings.duo_auto_mode_availability.to_s,
          ai_audit_events_storage_cascading_settings:
            "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}",
          duo_core_features_enabled: group.namespace_settings.duo_core_features_enabled.to_s,
          prompt_injection_protection_available: "true",
          prompt_injection_protection_level: "log_only",
          web_search_enabled: "false",
          web_search_available: "true",
          duo_workflow_file_attachments_enabled: "true",
          duo_workflow_file_attachments_available: "true",
          are_duo_settings_locked: group.namespace_settings.duo_features_enabled_locked?.to_s,
          duo_availability_admin_locked: group.namespace_settings.admin_locked_duo_features_enabled?.to_s,
          experiment_features_enabled: group.namespace_settings.experiment_features_enabled.to_s,
          prompt_cache_enabled: group.namespace_settings.model_prompt_cache_enabled.to_s,
          are_experiment_settings_allowed: (group.experiment_settings_allowed? && gitlab_com_subscription?).to_s,
          are_prompt_cache_settings_allowed: (group.prompt_cache_settings_allowed? && gitlab_com_subscription?).to_s,
          update_id: group.id,
          template_project_group_id: group.id,
          group_full_path: group.full_path,
          readiness_card_enabled: 'true',
          duo_workflow_available: "true",
          duo_workflow_mcp_available: "true",
          duo_agent_platform_enabled: "true",
          duo_workflow_mcp_enabled: "true",
          ai_usage_data_collection_available: "true",
          ai_usage_data_collection_enabled: "false",
          ai_catalog_restricted_to_group_hierarchy: "false",
          ai_catalog_restricted_to_group_hierarchy_available: "true",
          ai_audit_events_storage_enabled: "false",
          allow_all_unix_sockets: "false",
          allow_project_extension: "true",
          include_recommended_allowed: "false",
          enforce_on_local_clients: "false",
          require_sandbox: "false",
          require_sandbox_available: "true",
          foundational_agents_default_enabled: "true",
          foundational_agents_statuses: Gitlab::Json.generate([
            { reference: 'agent_1', name: 'Agent 1', description: 'First agent', enabled: true, isNew: false },
            { reference: 'agent_2', name: 'Agent 2', description: 'Second agent', enabled: nil, isNew: false }
          ]),
          show_foundational_agents_availability: "true",
          show_foundational_agents_per_agent_availability: "true",
          show_duo_agent_platform_enablement_setting: "true",
          duo_agent_platform_owner_enabled: ai_settings.duo_agent_platform_enabled.to_s,
          foundational_agents_owner_enabled: ai_settings.foundational_agents_default_enabled.to_s,
          root_ancestor_name: group.name,
          root_ancestor_cascading_settings: nil,
          duo_workflow_mcp_root_enabled: ai_settings.duo_workflow_mcp_enabled.to_s,
          mcp_servers_available: 'true',
          group_is_root: 'true',
          duo_orbit: '{}',
          is_saas: 'true',
          ai_minimum_access_level_to_execute: nil,
          ai_minimum_access_level_to_execute_async: Gitlab::Access::DEVELOPER,
          ai_settings_minimum_access_level_manage: nil,
          ai_settings_minimum_access_level_enable_on_projects: nil,
          available_foundational_flows: Gitlab::Json.generate([{
            name: 'Test Flow',
            description: 'Test Description',
            descriptionHtml: test_description_html,
            reference: 'test_flow/v1',
            isNew: false
          }]),
          selected_foundational_flow_references: '[]',
          duo_template_project: nil,
          duo_enterprise_active: 'false',
          code_review_flow_consent_given: 'false',
          namespace_access_rules: Gitlab::Json.dump(namespace_access_rules_result),
          new_group_path: "/groups/new?parent_id=#{group.id}#create-group-pane"
        }
      )
    end

    context 'when duo_auto_mode feature flag is disabled' do
      before do
        stub_feature_flags(duo_auto_mode: false)
      end

      it 'does not include duo auto mode settings' do
        expect(settings).not_to have_key(:duo_auto_mode_availability)
        expect(settings).not_to have_key(:duo_auto_mode_cascading_settings)
      end
    end

    context 'when not SaaS' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'returns ai_usage_data_collection_available as false' do
        expect(settings[:ai_usage_data_collection_available]).to eq('false')
      end

      it 'returns duo_workflow_file_attachments_available as false' do
        expect(settings[:duo_workflow_file_attachments_available]).to eq('false')
      end

      it 'returns the instance duo_agent_platform_enabled setting' do
        ::Ai::Setting.for_organization(group.organization).update!(duo_agent_platform_enabled: false)

        is_expected.to include(duo_agent_platform_enabled: 'false')
      end
    end

    context 'without an ai_settings record' do
      let(:group) { build(:group, namespace_settings: namespace_settings, id: 7) }

      it 'returns the expected data' do
        is_expected.to include(
          is_saas: 'true',
          duo_workflow_mcp_enabled: 'false',
          ai_usage_data_collection_available: 'true',
          ai_usage_data_collection_enabled: 'false',
          ai_catalog_restricted_to_group_hierarchy: 'false',
          ai_catalog_restricted_to_group_hierarchy_available: 'true',
          foundational_agents_default_enabled: 'true',
          duo_agent_platform_enabled: 'true',
          ai_minimum_access_level_to_execute: nil,
          ai_minimum_access_level_to_execute_async: Gitlab::Access::DEVELOPER,
          ai_settings_minimum_access_level_manage: nil,
          ai_settings_minimum_access_level_enable_on_projects: nil,
          allow_all_unix_sockets: "false",
          allow_project_extension: "true",
          include_recommended_allowed: "false",
          enforce_on_local_clients: "false",
          require_sandbox: "false",
          require_sandbox_available: "true"
        )
      end
    end

    describe 'web_search_available' do
      it 'is false for a subgroup' do
        allow(group).to receive(:root?).and_return(false)

        is_expected.to include(web_search_available: 'false')
      end

      it 'is false on Self-Managed' do
        stub_saas_features(gitlab_com_subscriptions: false)

        is_expected.to include(web_search_available: 'false')
      end
    end

    describe 'require_sandbox_available' do
      it 'is false for a subgroup' do
        allow(group).to receive(:root?).and_return(false)

        is_expected.to include(require_sandbox_available: 'false')
      end

      it 'is false on Self-Managed' do
        stub_saas_features(gitlab_com_subscriptions: false)

        is_expected.to include(require_sandbox_available: 'false')
      end
    end

    context 'when ai_catalog_restricted_to_group_hierarchy is true' do
      let(:ai_settings) do
        build(:namespace_ai_settings, ai_catalog_restricted_to_group_hierarchy: true)
      end

      it 'returns ai_catalog_restricted_to_group_hierarchy as "true"' do
        is_expected.to include(ai_catalog_restricted_to_group_hierarchy: 'true')
      end
    end

    context 'when the group is a subgroup' do
      before do
        allow(group).to receive(:root?).and_return(false)
      end

      it 'returns ai_catalog_restricted_to_group_hierarchy_available as "false"' do
        is_expected.to include(ai_catalog_restricted_to_group_hierarchy_available: 'false')
      end

      it 'returns duo_workflow_file_attachments_available as "false"' do
        is_expected.to include(duo_workflow_file_attachments_available: 'false')
      end

      context 'when the subgroup has its own stale duo_agent_platform_enabled value' do
        let(:ai_settings) { build(:namespace_ai_settings, duo_agent_platform_enabled: false) }
        let(:root_group) do
          build(:group, ai_settings: build(:namespace_ai_settings, duo_agent_platform_enabled: true))
        end

        before do
          allow(group).to receive(:root_ancestor).and_return(root_group)
        end

        it "returns the top-level group's value" do
          is_expected.to include(duo_agent_platform_enabled: 'true')
        end
      end
    end

    context 'when ai_settings minimum access levels have been set' do
      let(:ai_settings) do
        build(:namespace_ai_settings,
          minimum_access_level_execute: ::Gitlab::Access::DEVELOPER,
          minimum_access_level_execute_async: ::Gitlab::Access::GUEST,
          minimum_access_level_manage: ::Gitlab::Access::MAINTAINER,
          minimum_access_level_enable_on_projects: ::Gitlab::Access::OWNER)
      end

      it 'returns the expected data' do
        is_expected.to include(
          ai_minimum_access_level_to_execute: Gitlab::Access::DEVELOPER,
          ai_minimum_access_level_to_execute_async: Gitlab::Access::GUEST,
          ai_settings_minimum_access_level_manage: Gitlab::Access::MAINTAINER,
          ai_settings_minimum_access_level_enable_on_projects: Gitlab::Access::OWNER
        )
      end
    end

    context 'when group is on free tier (no ai_catalog license)' do
      before do
        stub_licensed_features(ai_catalog: false)
      end

      it 'returns duo_workflow_mcp_available as false' do
        is_expected.to include(
          duo_workflow_available: "true",
          duo_workflow_mcp_available: "false"
        )
      end
    end

    context 'with a group that is not a root namespace' do
      before do
        allow(group).to receive(:root?).and_return(false)
        allow(root_ancestor).to receive(:selected_foundational_flow_references).and_return(['test_flow/v1'])
        group.ai_settings = build(:namespace_ai_settings, duo_workflow_mcp_enabled: false)
      end

      it 'returns the expected data' do
        is_expected.to include(
          {
            duo_workflow_available: "false",
            duo_workflow_mcp_available: "false",
            duo_workflow_mcp_enabled: "false",
            ai_usage_data_collection_available: "false",
            available_foundational_flows: Gitlab::Json.generate([{
              name: 'Test Flow',
              description: 'Test Description',
              descriptionHtml: test_description_html,
              reference: 'test_flow/v1',
              isNew: false
            }]),
            selected_foundational_flow_references: '[]',
            group_is_root: 'false',
            duo_template_project: nil
          }
        )
      end
    end

    describe 'show_foundational_agents_availability' do
      context 'when group is not root' do
        before do
          allow(group).to receive(:root?).and_return(false)
        end

        it 'is false' do
          is_expected.to include({ show_foundational_agents_availability: "false" })
        end
      end

      context 'when group is not saas' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it 'is false' do
          is_expected.to include({ show_foundational_agents_availability: "false" })
        end
      end
    end

    describe "show_foudnational-agents_per_agent_availability" do
      context 'when group is not root' do
        before do
          allow(group).to receive(:root?).and_return(false)
        end

        it 'is false' do
          is_expected.to include({ show_foundational_agents_per_agent_availability: "false" })
        end
      end

      context 'when group is not saas' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it 'is false' do
          is_expected.to include({ show_foundational_agents_per_agent_availability: "false" })
        end
      end
    end

    describe 'show_duo_agent_platform_enablement_setting' do
      context 'when group is not root' do
        before do
          allow(group).to receive(:root?).and_return(false)
        end

        it 'is false' do
          is_expected.to include({ show_duo_agent_platform_enablement_setting: "false" })
        end
      end

      context 'when group is not saas' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it 'is false' do
          is_expected.to include({ show_duo_agent_platform_enablement_setting: "false" })
        end
      end
    end

    context 'with GitLab.com' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'return is_saas as true' do
        is_expected.to include(is_saas: 'false')
      end
    end

    context 'for the readiness section data' do
      let(:readiness_keys) do
        %i[
          duo_agent_platform_owner_enabled root_ancestor_cascading_settings
          foundational_agents_owner_enabled root_ancestor_name
          group_mcp_servers_path duo_workflow_mcp_root_enabled mcp_servers_available
          duo_orbit
        ]
      end

      let(:root_group) do
        build(:group, ai_settings: build(:namespace_ai_settings,
          duo_agent_platform_enabled: false, foundational_agents_default_enabled: false))
      end

      let(:root_ancestor_cascading_settings) do
        ::Gitlab::Json.dump(
          locked_by_ancestor: true,
          locked_by_application_setting: false,
          ancestor_namespace: { full_name: root_group.full_name, path: root_group.duo_settings_path }
        )
      end

      context 'when the duo_group_agent_readiness_settings feature flag is disabled' do
        before do
          stub_feature_flags(duo_group_agent_readiness_settings: false)
        end

        it 'does not include the readiness keys' do
          expect(settings.keys).not_to include(*readiness_keys)
        end
      end

      context 'when the viewer can read the MCP servers' do
        before do
          allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(current_user).and_return(true)
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(current_user, :read_ai_catalog_mcp_server, group).and_return(true)
        end

        it 'links the MCP row to the top-level group servers page' do
          expect(settings).to include(
            mcp_servers_available: 'true', group_is_root: 'true',
            group_mcp_servers_path: group_automate_mcp_servers_path(group)
          )
        end

        context 'for a subgroup' do
          before do
            allow(group).to receive_messages(root?: false, root_ancestor: root_group)
          end

          it "links the MCP row to the top-level group's servers page" do
            expect(settings).to include(
              mcp_servers_available: 'true', group_is_root: 'false',
              group_mcp_servers_path: group_automate_mcp_servers_path(root_group)
            )
          end

          context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
            before do
              stub_feature_flags(ai_catalog_group_inherited_consumers: false)
            end

            it 'omits the MCP servers path, because the subgroup has nothing to list' do
              expect(settings).to include(mcp_servers_available: 'true', group_is_root: 'false')
              expect(settings).not_to have_key(:group_mcp_servers_path)
            end
          end
        end
      end

      context 'when MCP servers are available but the viewer cannot read them' do
        before do
          allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(current_user).and_return(true)
        end

        it 'omits the MCP servers path and keeps the row' do
          expect(settings).to include(mcp_servers_available: 'true', group_is_root: 'true')
          expect(settings).not_to have_key(:group_mcp_servers_path)
        end
      end

      it 'hides the MCP row when MCP servers are not available to the viewer' do
        allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(current_user).and_return(false)

        expect(settings).to include(mcp_servers_available: 'false')
        expect(settings).not_to have_key(:group_mcp_servers_path)
      end

      context 'for the Orbit row' do
        subject(:orbit) { Gitlab::Json.safe_parse(settings[:duo_orbit]) }

        let(:orbit_eligible) { true }

        before do
          stub_saas_features(gitlab_com_subscriptions: true)
          allow(::Analytics::KnowledgeGraph).to receive(:enabled_for?).with(current_user).and_return(true)
          allow(::Analytics::Orbit::Billing).to receive(:account_for)
            .and_return(instance_double(::Analytics::Orbit::Billing::GroupAccount, eligible?: orbit_eligible))
          allow(Ability).to receive(:allowed?).and_call_original
        end

        it 'is empty when the knowledge graph is not configured' do
          allow(::Analytics::KnowledgeGraph).to receive(:enabled_for?).with(current_user).and_return(false)

          expect(orbit).to eq({})
        end

        context 'when the top-level group is not eligible for Orbit' do
          let(:orbit_eligible) { false }

          it { is_expected.to eq({}) }
        end

        context 'for a top-level group on GitLab.com' do
          before do
            allow(Ability).to receive(:allowed?)
              .with(current_user, :update_knowledge_graph_setting, group).and_return(true)
            allow(Ability).to receive(:allowed?).with(current_user, :start_orbit_trial, group).and_return(false)
          end

          it 'lets the Owner enable Orbit from the row' do
            expect(orbit).to eq(
              'enabled' => false,
              'can_enable' => true,
              'can_start_trial' => false,
              'root_group_path' => group.full_path,
              'graph_path' => dashboard_orbit_path,
              'settings_path' => group_settings_orbit_path(group)
            )
          end

          it 'lets the Owner start a trial from the row when one is offered' do
            allow(Ability).to receive(:allowed?).with(current_user, :start_orbit_trial, group).and_return(true)

            expect(orbit['can_start_trial']).to be(true)
          end

          it 'reports Orbit as enabled once the group has an enabled namespace' do
            allow(group).to receive(:knowledge_graph_enabled_namespace)
              .and_return(build(:knowledge_graph_enabled_namespace))

            expect(orbit['enabled']).to be(true)
          end
        end

        context 'for a top-level group on a self-managed instance' do
          before do
            stub_saas_features(gitlab_com_subscriptions: false)
            allow(Ability).to receive(:allowed?).with(current_user, any_args).and_return(false)
            allow(Ability).to receive(:allowed?)
              .with(current_user, :update_knowledge_graph_setting, group).and_return(true)
          end

          it 'lets the Owner enable Orbit from the row' do
            expect(orbit['can_enable']).to be(true)
          end
        end

        context 'for a subgroup' do
          before do
            allow(group).to receive_messages(root?: false, root_ancestor: root_group)
            allow(Ability).to receive(:allowed?)
              .with(current_user, :update_knowledge_graph_setting, root_group).and_return(true)
            allow(Ability).to receive(:allowed?).with(current_user, :start_orbit_trial, root_group).and_return(true)
          end

          it 'locks Enable and the trial to the top-level group' do
            expect(orbit).to include(
              'can_enable' => false,
              'can_start_trial' => false,
              'root_group_path' => root_group.full_path,
              'cascading_settings' => {
                'locked_by_ancestor' => true,
                'locked_by_application_setting' => false,
                'ancestor_namespace' => { 'full_name' => root_group.full_name, 'path' => root_group.duo_settings_path }
              }
            )
          end
        end
      end

      context 'for a subgroup on GitLab.com' do
        before do
          allow(group).to receive_messages(root?: false, root_ancestor: root_group)
        end

        it 'reads the Agent Platform and foundational agents switches from the top-level group' do
          expect(settings).to include(
            duo_agent_platform_owner_enabled: 'false',
            foundational_agents_owner_enabled: 'false',
            root_ancestor_name: root_group.name
          )
          expect(settings[:root_ancestor_cascading_settings]).to eq(root_ancestor_cascading_settings)
        end
      end

      context 'for a top-level group on a self-managed instance' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
          allow(group.organization).to receive(:foundational_agents_default_enabled).and_return(false)
          allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(group).and_return(false)
        end

        it 'reads the Agent Platform and foundational agents switches from the instance' do
          expect(settings).to include(
            duo_agent_platform_owner_enabled: 'false',
            foundational_agents_owner_enabled: 'false',
            root_ancestor_name: group.name,
            root_ancestor_cascading_settings: nil
          )
        end
      end

      context 'for a subgroup on a self-managed instance' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
          allow(group).to receive_messages(root?: false, root_ancestor: root_group)
          allow(root_group).to receive(:has_active_add_on_purchase?).and_return(false)
          allow(group.organization).to receive(:foundational_agents_default_enabled).and_return(false)
          allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(group).and_return(true)
        end

        it 'names the top-level group and locks to it' do
          expect(settings).to include(
            duo_agent_platform_owner_enabled: 'true',
            foundational_agents_owner_enabled: 'false',
            root_ancestor_name: root_group.name
          )
          expect(settings[:root_ancestor_cascading_settings]).to eq(root_ancestor_cascading_settings)
        end
      end
    end
  end

  describe 'group_amazon_q_settings_view_model_data' do
    subject(:group_amazon_q_settings_view_model_data) { helper.group_amazon_q_settings_view_model_data }

    before do
      group.amazon_q_integration = build(:amazon_q_integration, instance: false, auto_review_enabled: true)
    end

    it 'returns the expected data' do
      is_expected.to eq(
        {
          group_id: group.id.to_s,
          init_availability: group.namespace_settings.duo_availability.to_s,
          init_auto_review_enabled: true,
          duo_availability_cascading_settings: { locked_by_application_setting: false, locked_by_ancestor: false },
          are_duo_settings_locked: group.namespace_settings.duo_features_enabled_locked?,
          duo_availability_admin_locked: group.namespace_settings.admin_locked_duo_features_enabled?
        }
      )
    end
  end

  describe 'group_amazon_q_settings_view_model_json' do
    subject(:group_amazon_q_settings_view_model_json) { helper.group_amazon_q_settings_view_model_json }

    it 'returns the expected data' do
      is_expected.to eq(
        {
          groupId: "7",
          initAvailability: "default_on",
          initAutoReviewEnabled: false,
          areDuoSettingsLocked: false,
          duoAvailabilityAdminLocked: false,
          duoAvailabilityCascadingSettings: { lockedByApplicationSetting: false, lockedByAncestor: false }
        }.to_json
      )
    end
  end

  describe 'show_group_ai_settings_general?' do
    let(:duo_settings_available?) { true }

    # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Need persisted objects
    let(:root_ancestor) { create(:group) }
    let(:group) { create(:group, parent: root_ancestor) }
    # rubocop:enable RSpec/FactoryBot/AvoidCreate

    before do
      allow(GitlabSubscriptions::Duo)
        .to receive(:duo_settings_available?)
        .with(root_ancestor)
        .and_return(duo_settings_available?)
    end

    it { expect(helper).to be_show_group_ai_settings_general }

    context 'when group has no trial or add-on' do
      let(:duo_settings_available?) { false }

      it { expect(helper).not_to be_show_group_ai_settings_general }
    end
  end

  describe 'show_group_ai_settings_page?' do
    using RSpec::Parameterized::TableSyntax
    subject { helper.show_group_ai_settings_page? }

    where(:licensed_ai_features_available, :show_gitlab_duo_settings_app, :expected_result) do
      false | false | false
      false | true  | false
      true  | false | false
      true  | true  | true
    end

    with_them do
      before do
        allow(group).to receive(:licensed_ai_features_available?).and_return(licensed_ai_features_available)
        allow(helper).to receive(:show_gitlab_duo_settings_app?).with(group).and_return(show_gitlab_duo_settings_app)
      end

      it 'returns the expected result' do
        expect(helper.show_group_ai_settings_page?).to eq(expected_result)
      end
    end
  end

  describe '#show_virtual_registries_setting?' do
    it 'delegates to VirtualRegistries.any_registry_available_for_settings?' do
      allow(::VirtualRegistries).to receive(:any_registry_available_for_settings?)
        .with(group, current_user).and_return(true)

      expect(helper.show_virtual_registries_setting?(group)).to be true
    end

    it 'returns false when any_registry_available_for_settings? returns false' do
      allow(::VirtualRegistries).to receive(:any_registry_available_for_settings?)
        .with(group, current_user).and_return(false)

      expect(helper.show_virtual_registries_setting?(group)).to be false
    end
  end

  describe '#usage_billing_dashboard_data', :saas do
    let(:gitlab_com_subscriptions) { true }
    let(:plan_name_for_upgrading) { ::Plan::FREE }
    let(:plans_data) { [Hashie::Mash.new(id: 1, code: ::Plan::PREMIUM)] }

    subject { helper.usage_billing_dashboard_data(group, plans_data) }

    before do
      stub_saas_features(gitlab_com_subscriptions: gitlab_com_subscriptions)
      allow(group).to receive(:plan_name_for_upgrading).and_return(plan_name_for_upgrading)
    end

    it 'returns the expected data structure' do
      is_expected.to include(
        user_usage_path: include('__USERNAME__'),
        namespace_path: group.full_path,
        upgrade_button_path: include("gl_namespace_id=#{group.id}"),
        is_free: 'true'
      )
    end

    context 'when plan is not FREE' do
      let(:plan_name_for_upgrading) { ::Plan::PREMIUM }

      it { is_expected.to include(is_free: 'false') }
    end

    context 'when group has an active gitlab_credits add-on purchase' do
      before do
        allow(group).to receive(:has_active_add_on_purchase?).with(:gitlab_credits).and_return(true)
      end

      it { is_expected.to include(is_free: 'false') }
    end

    it 'includes purchase_credits_path' do
      is_expected.to include(
        purchase_credits_path: include("gl_namespace_id=#{group.id}", 'plan_type=gitlab_credits')
      )
    end

    it { is_expected.to include(credits_generalization_ui: 'true') }

    context 'when credits_generalization_ui feature flag is disabled' do
      before do
        stub_feature_flags(credits_generalization_ui: false)
      end

      it { is_expected.to include(credits_generalization_ui: 'false') }
    end

    context 'when the group has a subscription' do
      let(:group) do
        build_stubbed(:group,
          gitlab_subscription: build_stubbed(:gitlab_subscription, start_date: Date.new(2026, 3, 1)))
      end

      it { is_expected.to include(subscription_start_date: '2026-03-01') }
    end

    context 'when the group has no subscription' do
      it { is_expected.to include(subscription_start_date: nil) }
    end
  end

  describe '#seat_control_warning?' do
    subject { helper.seat_control_warning?(group) }

    context 'when SAML provider is enabled' do
      before do
        build_stubbed(:saml_provider, group: group)
      end

      it { is_expected.to be true }
    end

    context 'when SAML provider is not enabled' do
      it { is_expected.to be false }
    end
  end

  describe '#seat_control_saml_scim_warning' do
    it 'returns a BSO warning message' do
      result = helper.seat_control_saml_scim_warning

      expect(result).to include(
        'With restricted access turned on and if no seats are available, new users provisioned through ' \
          'SAML/SCIM are assigned the non-billable Minimal Access role.'
      )
      expect(result).to include('user/group/saml_sso/_index.md')
      expect(result).to include('user/group/saml_sso/scim_setup.md')
    end
  end

  describe '#ai_governance_settings_data', feature_category: :ai_governance do
    subject(:data) { helper.ai_governance_settings_data }

    let(:unlocked_cascading_settings) { "{\"locked_by_application_setting\":false,\"locked_by_ancestor\":false}" }

    before do
      namespace_settings.assign_attributes(
        ai_governance_enabled: true,
        lock_ai_governance_enabled: true,
        ai_audit_events_storage_enabled: true,
        lock_ai_audit_events_storage_enabled: true,
        ai_governance_dap_dashboard_enabled: true,
        lock_ai_governance_dap_dashboard_enabled: false,
        ai_governance_external_agents_dashboard_enabled: false,
        lock_ai_governance_external_agents_dashboard_enabled: true,
        ai_governance_mcp_auditing_enabled: true,
        lock_ai_governance_mcp_auditing_enabled: true
      )
    end

    it 'returns the AI Governance settings data' do
      expect(data).to eq(
        ai_governance_enabled: 'true',
        lock_ai_governance_enabled: 'true',
        ai_governance_cascading_settings: unlocked_cascading_settings,
        ai_audit_events_storage_enabled: 'true',
        lock_ai_audit_events_storage_enabled: 'true',
        ai_audit_events_storage_cascading_settings: unlocked_cascading_settings,
        ai_governance_dap_dashboard_enabled: 'true',
        lock_ai_governance_dap_dashboard_enabled: 'false',
        ai_governance_dap_dashboard_cascading_settings: unlocked_cascading_settings,
        ai_governance_external_agents_dashboard_enabled: 'false',
        lock_ai_governance_external_agents_dashboard_enabled: 'true',
        ai_governance_external_agents_dashboard_cascading_settings: unlocked_cascading_settings,
        ai_governance_mcp_auditing_enabled: 'true',
        lock_ai_governance_mcp_auditing_enabled: 'true',
        ai_governance_mcp_auditing_cascading_settings: unlocked_cascading_settings,
        update_path: ai_governance_group_settings_secure_path(group)
      )
    end

    context 'when an ancestor locks the settings' do
      let_it_be(:root_group) { create(:group) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- need persisted object
      let_it_be(:subgroup) { create(:group, parent: root_group) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- need persisted object

      before_all do
        root_group.reload.namespace_settings.update!(
          ai_governance_enabled: true,
          lock_ai_governance_enabled: true,
          ai_audit_events_storage_enabled: true,
          lock_ai_audit_events_storage_enabled: true,
          ai_governance_dap_dashboard_enabled: true,
          lock_ai_governance_dap_dashboard_enabled: true,
          ai_governance_external_agents_dashboard_enabled: true,
          lock_ai_governance_external_agents_dashboard_enabled: true,
          ai_governance_mcp_auditing_enabled: true,
          lock_ai_governance_mcp_auditing_enabled: true
        )
      end

      before do
        helper.instance_variable_set(:@group, subgroup)
      end

      it 'returns the inherited values and the ancestor lock', :aggregate_failures do
        expect(data).to include(
          ai_governance_enabled: 'true',
          lock_ai_governance_enabled: 'false',
          ai_audit_events_storage_enabled: 'true',
          lock_ai_audit_events_storage_enabled: 'false',
          ai_governance_dap_dashboard_enabled: 'true',
          lock_ai_governance_dap_dashboard_enabled: 'false',
          ai_governance_external_agents_dashboard_enabled: 'true',
          lock_ai_governance_external_agents_dashboard_enabled: 'false',
          ai_governance_mcp_auditing_enabled: 'true',
          lock_ai_governance_mcp_auditing_enabled: 'false'
        )

        %i[
          ai_governance_cascading_settings
          ai_audit_events_storage_cascading_settings
          ai_governance_dap_dashboard_cascading_settings
          ai_governance_external_agents_dashboard_cascading_settings
          ai_governance_mcp_auditing_cascading_settings
        ].each do |key|
          expect(Gitlab::Json::SafeParser.parse(data[key])).to include(
            'locked_by_ancestor' => true,
            'ancestor_namespace' => { 'full_name' => root_group.full_name, 'path' => edit_group_path(root_group) }
          )
        end
      end
    end
  end
end
