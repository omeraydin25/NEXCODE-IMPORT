# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Projects::SuperSidebarMenus::DuoAgentsMenu, feature_category: :duo_agent_platform do
  let_it_be(:project) { build_stubbed(:project) }
  let_it_be(:user) { build_stubbed(:user) }
  let(:context) { Sidebars::Projects::Context.new(current_user: user, container: project) }

  subject(:menu) { described_class.new(context) }

  before do
    stub_feature_flags(ai_catalog_unified_views: false, ai_governance_session_gate: false)
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_item, project).and_return(false)
  end

  describe '#configure_menu_items' do
    using RSpec::Parameterized::TableSyntax

    where(:duo_features_enabled, :duo_remote_flows_enabled, :can_read_ai_flow_trigger,
      :read_flow_permission, :read_mcp_server_permission, :configure_result, :expected_items) do
      true  | true  | false | false | false | true  | [:ai_catalog_agents, :agents_runs]
      true  | true  | true  | true  | false | true  | [:ai_catalog_agents, :ai_flows,
        :ai_flow_triggers, :agents_runs]
      true  | true  | true  | false | false | true  | [:ai_catalog_agents, :ai_flow_triggers,
        :agents_runs]
      true  | false | false | false | false | true  | [:ai_catalog_agents]
      true  | false | true  | true  | false | true  | [:ai_catalog_agents, :ai_flows,
        :ai_flow_triggers]
      true  | false | true  | false | false | true  | [:ai_catalog_agents, :ai_flow_triggers]
      false | true  | false | false | false | false | []
      false | true  | true  | false | false | false | []
      false | true  | true  | true  | false | false | []
      false | false | false | false | false | false | []
      false | false | true  | false | false | false | []
      true  | true  | false | false | true  | true  | [:ai_catalog_agents, :agents_runs,
        :ai_catalog_mcp_servers]
      true  | true  | true  | true  | true  | true  | [:ai_catalog_agents, :ai_flows,
        :ai_flow_triggers, :agents_runs, :ai_catalog_mcp_servers]
      true  | false | false | false | true  | true  | [:ai_catalog_agents,
        :ai_catalog_mcp_servers]
      false | false | false | false | true  | false | []
    end

    with_them do
      before do
        stub_feature_flags(dap_software_factory: false)
        project.project_setting.assign_attributes(
          duo_remote_flows_enabled: duo_remote_flows_enabled,
          duo_features_enabled: duo_features_enabled
        )
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
        allow(Ability).to receive(:allowed?)
          .with(user, :read_ai_flow_trigger, project).and_return(can_read_ai_flow_trigger)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(read_flow_permission)
        allow(Ability).to receive(:allowed?)
          .with(user, :read_ai_foundational_flow, project).and_return(read_flow_permission)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server,
          project).and_return(read_mcp_server_permission)
      end

      it "returns correct configure result" do
        expect(menu.configure_menu_items).to eq(configure_result)
      end

      it "renders expected menu items" do
        expect(menu.renderable_items.size).to eq(expected_items.size)

        if expected_items.any?
          expect(menu.renderable_items.map(&:item_id)).to match_array(expected_items)
        else
          expect(menu.renderable_items).to be_empty
        end
      end
    end
  end

  context 'when current_user is nil' do
    let(:context) { Sidebars::Projects::Context.new(current_user: nil, container: project) }

    it 'returns false' do
      expect(menu.configure_menu_items).to be false
    end
  end

  describe "when user can only read foundational flows" do
    before do
      project.project_setting.assign_attributes(
        duo_remote_flows_enabled: true,
        duo_features_enabled: true
      )
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)
    end

    it 'shows the flows menu item' do
      expect(menu.renderable_items.map(&:item_id)).to include(:ai_flows)
    end
  end

  describe 'skills menu item' do
    before do
      project.project_setting.assign_attributes(duo_features_enabled: true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_item, project).and_return(true)
    end

    it 'is shown when the feature flag is enabled and the user can read catalog items' do
      expect(menu.renderable_items.map(&:item_id)).to include(:ai_catalog_skills)
    end

    it 'links to the project automate skills path' do
      item = menu.renderable_items.find { |menu_item| menu_item.item_id == :ai_catalog_skills }

      expect(item.link).to eq("/#{project.full_path}/-/automate/skills")
    end

    context 'when the user cannot read catalog items' do
      before do
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_item, project).and_return(false)
      end

      it 'is not shown' do
        expect(menu.renderable_items.map(&:item_id)).not_to include(:ai_catalog_skills)
      end
    end

    context 'when the ai_catalog_skills feature flag is disabled' do
      before do
        stub_feature_flags(ai_catalog_skills: false)
      end

      it 'is not shown' do
        expect(menu.renderable_items.map(&:item_id)).not_to include(:ai_catalog_skills)
      end
    end
  end

  describe '#title' do
    it 'returns AI' do
      expect(menu.title).to eq('AI')
    end
  end

  describe '#sprite_icon' do
    it 'returns correct icon' do
      expect(menu.sprite_icon).to eq('tanuki-ai')
    end
  end

  describe 'agents runs menu item' do
    before do
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)

      project.project_setting.assign_attributes(duo_remote_flows_enabled: true, duo_features_enabled: true)
      menu.configure_menu_items
    end

    let(:menu_item) { menu.renderable_items.find { |item| item.item_id == :agents_runs } }

    it 'has correct title' do
      expect(menu_item.title).to eq('Sessions')
    end

    it 'has correct link' do
      expect(menu_item.link).to eq("/#{project.full_path}/-/automate/agent-sessions")
    end

    it 'has correct active routes' do
      expect(menu_item.active_routes).to eq(path_starts_with: "/#{project.full_path}/-/automate/agent-sessions")
    end

    it 'has correct item id' do
      expect(menu_item.item_id).to eq(:agents_runs)
    end
  end

  describe 'flow triggers menu item' do
    context 'when user can manage ai flow triggers' do
      let(:duo_automations) { true }
      let(:flow_triggers_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_flow_triggers } }

      before do
        stub_feature_flags(duo_automations: duo_automations)
        project.project_setting.duo_features_enabled = true
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :update_ai_flow_trigger, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)
        menu.configure_menu_items
      end

      it 'has correct title, description and icon' do
        expect(flow_triggers_menu_item.title).to eq(s_('DuoAgentsPlatform|Automations'))
        expect(flow_triggers_menu_item.description).to eq(_('Manage AI flow automations'))
        expect(flow_triggers_menu_item.serialize_for_super_sidebar[:library_icon]).to eq('bolt')
        expect(flow_triggers_menu_item.search_keywords).to eq([s_('DuoAgentsPlatform|Triggers')])
      end

      context 'when duo_automations feature flag is disabled' do
        let(:duo_automations) { false }

        it 'has the trigger title, description and icon' do
          expect(flow_triggers_menu_item.title).to eq(s_('DuoAgentsPlatform|Triggers'))
          expect(flow_triggers_menu_item.description).to eq(_('Manage AI flow triggers'))
          expect(flow_triggers_menu_item.serialize_for_super_sidebar[:library_icon]).to eq('trigger-source')
          expect(flow_triggers_menu_item.search_keywords).to be_nil
        end
      end

      it 'has correct link' do
        expect(flow_triggers_menu_item.link).to eq("/#{project.full_path}/-/automate/triggers")
      end

      it 'has correct active routes' do
        expect(flow_triggers_menu_item.active_routes)
          .to eq(path_starts_with: "/#{project.full_path}/-/automate/triggers")
      end

      it 'has correct item id' do
        expect(flow_triggers_menu_item.item_id).to eq(:ai_flow_triggers)
      end
    end

    context 'when user cannot manage ai flow triggers' do
      before do
        project.project_setting.duo_features_enabled = true
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)
        menu.configure_menu_items
      end

      it 'does not render flow triggers menu item' do
        flow_triggers_menu_item = menu.renderable_items.find { |item| item.item_id == :ai_flow_triggers }
        expect(flow_triggers_menu_item).to be_nil
      end
    end
  end

  describe 'software factory menu item' do
    # StageCheck excludes personal namespaces, so this needs a group-owned project.
    let_it_be(:root_group) { build_stubbed(:group) }
    let_it_be(:project) { build_stubbed(:project, namespace: root_group) }

    let(:can_update_ai_flow_trigger) { true }
    let(:software_factory_menu_item) do
      menu.renderable_items.find { |item| item.item_id == :dap_software_factory }
    end

    before do
      stub_licensed_features(ai_catalog: true)
      project.project_setting.duo_features_enabled = true
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(true)
      allow(Ability).to receive(:allowed?)
        .with(user, :update_ai_flow_trigger, project).and_return(can_update_ai_flow_trigger)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)
    end

    it 'links to the software factory page' do
      menu.configure_menu_items

      expect(software_factory_menu_item.link).to eq("/#{project.full_path}/-/automate/software-factory")
    end

    context 'when the dap_software_factory feature flag is disabled' do
      before do
        stub_feature_flags(dap_software_factory: false)
      end

      it 'does not render the menu item' do
        menu.configure_menu_items

        expect(software_factory_menu_item).to be_nil
      end
    end

    context 'when user cannot update ai flow triggers' do
      let(:can_update_ai_flow_trigger) { false }

      it 'does not render the menu item' do
        menu.configure_menu_items

        expect(software_factory_menu_item).to be_nil
      end
    end
  end

  describe 'agents menu item' do
    before do
      project.project_setting.duo_features_enabled = true
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)

      menu.configure_menu_items
    end

    let(:agents_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_catalog_agents } }

    it 'has correct link' do
      expect(agents_menu_item.link).to eq("/#{project.full_path}/-/automate/agents")
    end

    it 'has correct active routes' do
      expect(agents_menu_item.active_routes).to eq(path_starts_with: "/#{project.full_path}/-/automate/agents")
    end

    it 'has correct item id' do
      expect(agents_menu_item.item_id).to eq(:ai_catalog_agents)
    end
  end

  describe 'flows menu item' do
    before do
      project.project_setting.duo_features_enabled = true
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(true)

      menu.configure_menu_items
    end

    let(:flows_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_flows } }

    it 'has correct title' do
      expect(flows_menu_item.title).to eq('Flows')
    end

    it 'has correct link' do
      expect(flows_menu_item.link).to eq("/#{project.full_path}/-/automate/flows")
    end

    it 'has correct active routes' do
      expect(flows_menu_item.active_routes).to eq(path_starts_with: "/#{project.full_path}/-/automate/flows")
    end

    it 'has correct item id' do
      expect(flows_menu_item.item_id).to eq(:ai_flows)
    end

    context 'when user has read_ai_foundational_flow but not read_ai_catalog_flow permission' do
      before do
        project.project_setting.duo_features_enabled = true
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(true)

        menu.configure_menu_items
      end

      it 'still shows the flows menu item' do
        flows_menu_item = menu.renderable_items.find { |item| item.item_id == :ai_flows }
        expect(flows_menu_item).not_to be_nil
        expect(flows_menu_item.title).to eq('Flows')
      end
    end

    context 'when user has neither read_ai_foundational_flow nor read_ai_catalog_flow permission' do
      let(:configured_menu) { described_class.new(context) }

      before do
        project.project_setting.assign_attributes(duo_features_enabled: true, duo_remote_flows_enabled: false)
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(false)

        configured_menu.configure_menu_items
      end

      it 'does not show the flows menu item' do
        flows_menu_item = configured_menu.renderable_items.find { |item| item.item_id == :ai_flows }
        expect(flows_menu_item).to be_nil
      end
    end
  end

  describe 'mcp servers menu item' do
    before do
      project.project_setting.duo_features_enabled = true
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(true)

      menu.configure_menu_items
    end

    let(:mcp_servers_menu_item) do
      menu.renderable_items.find { |item| item.item_id == :ai_catalog_mcp_servers }
    end

    it 'has correct title' do
      expect(mcp_servers_menu_item.title).to eq('MCP servers')
    end

    it 'has correct link' do
      expect(mcp_servers_menu_item.link).to eq("/#{project.full_path}/-/automate/mcp-servers")
    end

    it 'has correct active routes' do
      expect(mcp_servers_menu_item.active_routes)
        .to eq(path_starts_with: "/#{project.full_path}/-/automate/mcp-servers")
    end

    it 'has correct item id' do
      expect(mcp_servers_menu_item.item_id).to eq(:ai_catalog_mcp_servers)
    end

    it 'has correct icon' do
      expect(mcp_servers_menu_item.serialize_for_super_sidebar[:library_icon]).to eq('mcp')
    end

    it 'has a description' do
      expect(mcp_servers_menu_item.description).to eq(s_('AICatalog|Connect MCP servers to extend agent tooling'))
    end

    context 'when user does not have read_ai_catalog_mcp_server permission' do
      let(:configured_menu) { described_class.new(context) }

      before do
        project.project_setting.duo_features_enabled = false
        allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(false)

        configured_menu.configure_menu_items
      end

      it 'does not show the mcp servers menu item' do
        item = configured_menu.renderable_items.find { |i| i.item_id == :ai_catalog_mcp_servers }
        expect(item).to be_nil
      end
    end
  end

  describe 'governance menu item' do
    let_it_be(:root_group) { build_stubbed(:group) }
    let_it_be(:group_project) { build_stubbed(:project, namespace: root_group) }
    let(:context) { Sidebars::Projects::Context.new(current_user: user, container: group_project) }

    let(:root_ancestor) { root_group }
    let(:duo_features_enabled) { true }

    let(:governance_menu_item) { menu.renderable_items.find { |item| item.item_id == :governance } }

    before do
      group_project.project_setting.assign_attributes(duo_features_enabled: duo_features_enabled)
      allow(group_project).to receive_messages(root_ancestor: root_ancestor)
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, group_project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, group_project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group_project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group_project).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group_project).and_return(false)

      menu.configure_menu_items
    end

    it 'has correct title' do
      expect(governance_menu_item.title).to eq('Governance')
    end

    it 'has correct link' do
      expect(governance_menu_item.link).to eq("/#{group_project.full_path}/-/automate/governance")
    end

    it 'has correct active routes' do
      expect(governance_menu_item.active_routes).to eq(path: 'projects/automate/governance#index')
    end

    it 'has a Feature Library description and the add-on tier', :aggregate_failures do
      serialized = governance_menu_item.serialize_for_super_sidebar

      expect(serialized[:library_icon]).to eq('tanuki-ai')
      expect(serialized[:description]).to eq('Monitor and control AI agents in your project')
      expect(serialized[:tier]).to eq(:add_on)
    end

    context 'when the project is in a personal namespace' do
      let(:root_ancestor) { build_stubbed(:user_namespace) }

      it 'does not show the governance menu item' do
        expect(governance_menu_item).to be_nil
      end
    end

    context 'when duo_features_enabled is false' do
      let(:duo_features_enabled) { false }

      it 'does not show the governance menu item' do
        expect(governance_menu_item).to be_nil
      end

      context 'with the ai_governance_session_gate feature flag enabled' do
        before do
          stub_feature_flags(ai_governance_session_gate: true)
          menu.configure_menu_items
        end

        it 'shows only the governance menu item' do
          expect(menu.renderable_items.map(&:item_id)).to contain_exactly(:governance)
        end

        context 'when the project is in a personal namespace' do
          let(:root_ancestor) { build_stubbed(:user_namespace) }

          it 'does not show the governance menu item' do
            expect(menu.renderable_items).to be_empty
          end
        end
      end
    end
  end

  context 'when ai_catalog_unified_views feature flag is enabled' do
    before do
      stub_feature_flags(ai_catalog_unified_views: user, ai_catalog_skills: true)
      project.project_setting.assign_attributes(duo_remote_flows_enabled: true, duo_features_enabled: true)
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_item, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(true)
    end

    let(:item_ids) { menu.renderable_items.map(&:item_id) }
    let(:ai_catalog_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_catalog } }

    it 'replaces the agents, flows and skills items with the AI Catalog item', :aggregate_failures do
      expect(item_ids.first).to eq(:ai_catalog)
      expect(item_ids).to include(:ai_flow_triggers, :agents_runs, :ai_catalog_mcp_servers)
      expect(item_ids).not_to include(:ai_catalog_agents, :ai_flows, :ai_catalog_skills)
    end

    it 'links the AI Catalog item to the project AI Catalog page', :aggregate_failures do
      link = "/#{project.full_path}/-/automate"

      expect(ai_catalog_menu_item.title).to eq('AI Catalog')
      expect(ai_catalog_menu_item.link).to eq(link)
      expect(ai_catalog_menu_item.active_routes).to eq(
        page: link,
        path_starts_with: %W[
          #{link}/agents #{link}/foundational_agents #{link}/flows #{link}/skills
        ]
      )
    end

    context 'when duo_remote_flows_enabled is false' do
      before do
        project.project_setting.assign_attributes(duo_remote_flows_enabled: false)
      end

      it 'still shows the AI Catalog item but hides sessions', :aggregate_failures do
        expect(item_ids).to include(:ai_catalog)
        expect(item_ids).not_to include(:agents_runs)
      end
    end
  end

  describe 'Feature Library metadata' do
    before do
      project.project_setting.assign_attributes(duo_remote_flows_enabled: true, duo_features_enabled: true)
      allow(Ability).to receive(:allowed?).with(user, :duo_workflow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_flow_trigger, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :update_ai_flow_trigger, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, project).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, project).and_return(true)
    end

    it 'gives every renderable item a library_icon and add_on tier', :aggregate_failures do
      menu.configure_menu_items
      serialized = menu.renderable_items.map(&:serialize_for_super_sidebar)

      expect(serialized).to be_present
      expect(serialized).to all(include(:library_icon))
      expect(serialized.pluck(:tier)).to all(eq(:add_on))
    end
  end
end
