# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Groups::SuperSidebarMenus::DuoAgentsMenu, feature_category: :duo_agent_platform do
  let_it_be(:group) { build_stubbed(:group) }
  let_it_be(:user) { build_stubbed(:user) }
  let(:context) { Sidebars::Groups::Context.new(current_user: user, container: group) }
  let(:read_integration_permission) { false }

  subject(:menu) { described_class.new(context) }

  before do
    stub_feature_flags(ai_catalog_unified_views: false, ai_governance_session_gate: false)
    allow(group).to receive(:duo_features_enabled).and_return(true)
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :read_anthropic_compliance_integration, group)
      .and_return(read_integration_permission)
  end

  describe '#configure_menu_items' do
    using RSpec::Parameterized::TableSyntax

    where(:read_flow_permission, :read_mcp_server_permission, :configure_result, :expected_items) do
      true  | false | true | [:ai_agents, :ai_flows, :governance]
      true  | true  | true | [:ai_agents, :ai_flows, :ai_catalog_mcp_servers, :governance]
      false | true  | true | [:ai_agents, :ai_catalog_mcp_servers, :governance]
      false | false | true | [:ai_agents, :governance]
    end

    with_them do
      before do
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(read_flow_permission)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow,
          group).and_return(read_flow_permission)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server,
          group).and_return(read_mcp_server_permission)
      end

      it "returns correct configure result" do
        expect(menu.configure_menu_items).to eq(configure_result)
      end

      it "renders expected menu items" do
        expect(menu.renderable_items.size).to eq(expected_items.size)
        expect(menu.renderable_items.map(&:item_id)).to match_array(expected_items)
      end
    end
  end

  context 'when the user can read the integration' do
    let(:read_integration_permission) { true }

    before do
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(true)
    end

    it 'lists Integrations before Governance, as in the design' do
      expect(menu.renderable_items.map(&:item_id)).to eq(
        %i[ai_agents ai_flows ai_catalog_mcp_servers ai_integrations governance]
      )
    end
  end

  context 'when current_user is nil' do
    let(:context) { Sidebars::Groups::Context.new(current_user: nil, container: group) }

    it 'returns false' do
      expect(menu.configure_menu_items).to be false
    end
  end

  context 'when duo_features_enabled is false' do
    before do
      allow(group).to receive(:duo_features_enabled).and_return(false)
    end

    it 'returns false' do
      expect(menu.configure_menu_items).to be false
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

  describe 'agents menu item' do
    before do
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_item_consumer, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)

      menu.configure_menu_items
    end

    let(:agents_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_agents } }

    it 'has correct link' do
      expect(agents_menu_item.link).to eq("/groups/#{group.full_path}/-/automate/agents")
    end

    it 'has correct active routes' do
      expect(agents_menu_item.active_routes).to eq(path_starts_with: "/groups/#{group.full_path}/-/automate/agents")
    end

    it 'has correct item id' do
      expect(agents_menu_item.item_id).to eq(:ai_agents)
    end
  end

  describe 'flows menu item' do
    before do
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)

      menu.configure_menu_items
    end

    let(:flows_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_flows } }

    it 'has correct title' do
      expect(flows_menu_item.title).to eq('Flows')
    end

    it 'has correct link' do
      expect(flows_menu_item.link).to eq("/groups/#{group.full_path}/-/automate/flows")
    end

    it 'has correct active routes' do
      expect(flows_menu_item.active_routes).to eq(path_starts_with: "/groups/#{group.full_path}/-/automate/flows")
    end

    it 'has correct item id' do
      expect(flows_menu_item.item_id).to eq(:ai_flows)
    end

    context 'when user has read_ai_foundational_flow but not read_ai_catalog_flow permission' do
      before do
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(true)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)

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
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)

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
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(true)

      menu.configure_menu_items
    end

    let(:mcp_servers_menu_item) do
      menu.renderable_items.find { |item| item.item_id == :ai_catalog_mcp_servers }
    end

    it 'has correct title' do
      expect(mcp_servers_menu_item.title).to eq('MCP servers')
    end

    it 'has correct link' do
      expect(mcp_servers_menu_item.link).to eq("/groups/#{group.full_path}/-/automate/mcp-servers")
    end

    it 'has correct active routes' do
      expect(mcp_servers_menu_item.active_routes)
        .to eq(path_starts_with: "/groups/#{group.full_path}/-/automate/mcp-servers")
    end

    it 'has correct item id' do
      expect(mcp_servers_menu_item.item_id).to eq(:ai_catalog_mcp_servers)
    end

    it 'has correct icon' do
      expect(mcp_servers_menu_item.serialize_for_super_sidebar[:library_icon]).to eq('mcp')
    end

    context 'when user does not have read_ai_catalog_mcp_server permission' do
      let(:configured_menu) { described_class.new(context) }

      before do
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(false)
        allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)

        configured_menu.configure_menu_items
      end

      it 'does not show the mcp servers menu item' do
        item = configured_menu.renderable_items.find { |i| i.item_id == :ai_catalog_mcp_servers }
        expect(item).to be_nil
      end
    end
  end

  describe 'governance menu item' do
    before do
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)
      allow(group).to receive_messages(
        root?: root_group,
        duo_features_enabled: duo_features_enabled
      )

      menu.configure_menu_items
    end

    let(:root_group) { true }
    let(:duo_features_enabled) { true }

    let(:governance_menu_item) { menu.renderable_items.find { |item| item.item_id == :governance } }

    it 'has correct title', :aggregate_failures do
      expect(governance_menu_item).to be_present
      expect(governance_menu_item.title).to eq('Governance')
    end

    it 'has correct link' do
      expect(governance_menu_item.link)
        .to eq("/groups/#{group.full_path}/-/automate/governance")
    end

    it 'has correct active routes' do
      expect(governance_menu_item.active_routes)
        .to eq(path: 'groups/automate/governance#index')
    end

    it 'has a Feature Library description and the add-on tier', :aggregate_failures do
      serialized = governance_menu_item.serialize_for_super_sidebar

      expect(serialized[:description]).to be_present
      expect(serialized[:tier]).to eq(:add_on)
    end

    context 'when container is a subgroup' do
      let(:root_group) { false }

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

        context 'when container is a subgroup' do
          let(:root_group) { false }

          it 'does not show the governance menu item' do
            expect(menu.renderable_items).to be_empty
          end
        end
      end
    end
  end

  describe 'integrations menu item' do
    let(:read_integration_permission) { true }
    let(:duo_features_enabled) { true }
    let(:integrations_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_integrations } }

    before do
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(false)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(false)
      allow(group).to receive(:duo_features_enabled).and_return(duo_features_enabled)
    end

    it 'has correct title' do
      expect(integrations_menu_item.title).to eq('Integrations')
    end

    it 'has correct link' do
      expect(integrations_menu_item.link).to eq("/groups/#{group.full_path}/-/automate/integrations")
    end

    it 'has correct active routes' do
      expect(integrations_menu_item.active_routes).to eq(
        path: %w[groups/automate/integrations#index groups/automate/integrations#anthropic_compliance]
      )
    end

    it 'has a Feature Library description and the add-on tier', :aggregate_failures do
      serialized = integrations_menu_item.serialize_for_super_sidebar

      expect(serialized[:description]).to be_present
      expect(serialized[:tier]).to eq(:add_on)
    end

    context 'when the user cannot read the integration' do
      let(:read_integration_permission) { false }

      it 'does not show the integrations menu item' do
        expect(integrations_menu_item).to be_nil
      end
    end

    context 'when duo_features_enabled is false' do
      let(:duo_features_enabled) { false }

      it 'shows only the integrations menu item' do
        expect(menu.renderable_items.map(&:item_id)).to contain_exactly(:ai_integrations)
      end
    end
  end

  context 'when ai_catalog_unified_views feature flag is enabled' do
    before do
      stub_feature_flags(ai_catalog_unified_views: user)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(true)
    end

    let(:ai_catalog_menu_item) { menu.renderable_items.find { |item| item.item_id == :ai_catalog } }

    it 'replaces the agents and flows items with the AI Catalog item and keeps MCP servers' do
      expect(menu.renderable_items.map(&:item_id)).to match_array([:ai_catalog, :ai_catalog_mcp_servers, :governance])
    end

    it 'links the AI Catalog item to the group AI Catalog page', :aggregate_failures do
      link = "/groups/#{group.full_path}/-/automate"

      expect(ai_catalog_menu_item.title).to eq('AI Catalog')
      expect(ai_catalog_menu_item.link).to eq(link)
      expect(ai_catalog_menu_item.active_routes).to eq(
        page: link,
        path_starts_with: %W[
          #{link}/agents #{link}/foundational_agents #{link}/flows #{link}/skills
        ]
      )
    end
  end

  describe 'Feature Library metadata' do
    before do
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_foundational_flow, group).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :read_ai_catalog_mcp_server, group).and_return(true)
    end

    # Governance has its own tier, covered in the governance menu item examples.
    it 'gives every renderable item a library_icon and add_on tier', :aggregate_failures do
      menu.configure_menu_items
      serialized = menu.renderable_items
        .reject { |item| item.item_id == :governance }
        .map(&:serialize_for_super_sidebar)

      expect(serialized).to be_present
      expect(serialized).to all(include(:library_icon))
      expect(serialized.pluck(:tier)).to all(eq(:add_on))
    end
  end
end
