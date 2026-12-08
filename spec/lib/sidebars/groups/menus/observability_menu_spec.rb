# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Groups::Menus::ObservabilityMenu, feature_category: :observability do
  include StubMemberAccessLevel
  let_it_be(:user) { build_stubbed(:user) }
  let_it_be(:group) { build_stubbed(:group, :private) }

  let(:context) { Sidebars::Groups::Context.new(current_user: user, container: group) }

  let(:own_setting) { instance_double(Observability::GroupO11ySetting, persisted?: true, group: group, group_id: group.id) }

  subject(:observability_menu) { described_class.new(context) }

  def stub_observability_setting(setting)
    allow(Observability::GroupO11ySetting).to receive(:observability_setting_for).with(group).and_return(setting)
  end

  shared_context 'with observability sass features enabled and setting persisted' do
    before do
      stub_feature_flags(observability_sass_features: group)
      stub_member_access_level(group, developer: user)
      stub_observability_setting(own_setting)
      observability_menu.configure_menu_items
    end
  end

  describe '#configure_menu_items' do
    context 'when observability_sass_features feature flag is enabled' do
      before do
        stub_feature_flags(observability_sass_features: group)
      end

      context 'when the group has its own observability setting' do
        before do
          stub_member_access_level(group, developer: user)
          stub_observability_setting(own_setting)
        end

        it 'adds all observability menu items' do
          expected_menu_items = [
            :services,
            :traces_explorer,
            :logs_explorer,
            :metrics_explorer,
            :infrastructure_monitoring,
            :dashboard,
            :messaging_queues,
            :api_monitoring,
            :alerts,
            :exceptions,
            :service_map,
            :notification_channels,
            :api_keys,
            :setup
          ]

          expect(observability_menu.renderable_items.map(&:item_id)).to match_array(expected_menu_items)
        end
      end

      context 'when no observability setting covers the group' do
        before do
          stub_member_access_level(group, developer: user)
          stub_observability_setting(nil)
        end

        it 'does not add observability menu items' do
          expected_menu_items = [:setup]

          expect(observability_menu.renderable_items.map(&:item_id)).to match_array(expected_menu_items)
        end
      end
    end

    context 'when observability_sass_features feature flag is disabled' do
      before do
        stub_feature_flags(observability_sass_features: false)
      end

      it 'returns false and does not add any menu items' do
        expect(observability_menu.configure_menu_items).to be false
        expect(observability_menu.renderable_items).to be_empty
      end
    end
  end

  describe 'user login status' do
    let(:group) { build_stubbed(:group, :private) }

    context 'when user is logged in' do
      let(:user) { build_stubbed(:user) }
      let(:context) { Sidebars::Groups::Context.new(current_user: user, container: group) }

      subject(:observability_menu) { described_class.new(context) }

      before do
        stub_feature_flags(observability_sass_features: group)
        stub_member_access_level(group, developer: user)
        stub_observability_setting(own_setting)
      end

      it 'returns menu items when logged in and features enabled' do
        expect(observability_menu.configure_menu_items).to be true
        expect(observability_menu.renderable_items).not_to be_empty
      end
    end

    context 'when user is not logged in' do
      let(:user) { nil }
      let(:context) { Sidebars::Groups::Context.new(current_user: user, container: group) }

      subject(:observability_menu) { described_class.new(context) }

      before do
        stub_feature_flags(observability_sass_features: group)
        stub_observability_setting(own_setting)
      end

      it 'returns false and does not add any menu items when not logged in' do
        expect(observability_menu.configure_menu_items).to be false
        expect(observability_menu.renderable_items).to be_empty
      end
    end
  end

  describe '#title, #sprite_icon, #link' do
    include_context 'with observability sass features enabled and setting persisted'

    it 'has the right title' do
      expect(observability_menu.title).to eq(_('Observe'))
    end

    it 'has the right sprite icon' do
      expect(observability_menu.sprite_icon).to eq('eye')
    end

    it 'has the right link' do
      expect(observability_menu.link).to eq(observability_menu.send(:logs_explorer_menu_item).link)
    end

    context 'when logs_explorer_menu_item does not render' do
      before do
        menu_item = instance_double(::Sidebars::MenuItem, render?: false)
        allow(observability_menu).to receive(:logs_explorer_menu_item).and_return(menu_item)
      end

      it 'returns nil' do
        expect(observability_menu.link).to be_nil
      end
    end
  end

  describe '#active_routes' do
    include_context 'with observability sass features enabled and setting persisted'

    it 'has the right active routes' do
      expect(observability_menu.active_routes).to eq({ controller: 'groups/observability' })
    end
  end

  describe '#extra_container_html_options' do
    it 'has the right container options' do
      expect(observability_menu.extra_container_html_options).to eq({ class: 'shortcuts-observability' })
    end
  end

  describe '#serialize_as_menu_item_args' do
    it_behaves_like 'not serializable as super_sidebar_menu_args' do
      let(:menu) { described_class.new(context) }
    end
  end

  describe '#menu items links' do
    include_context 'with observability sass features enabled and setting persisted'

    it 'has the right links for each menu item' do
      menu_items = observability_menu.renderable_items

      expect(menu_items.find { |i| i.item_id == :services }.link).to include('services')
      expect(menu_items.find { |i| i.item_id == :traces_explorer }.link).to include('traces-explorer')
      expect(menu_items.find { |i| i.item_id == :logs_explorer }.link).to include('logs/logs-explorer')
      expect(menu_items.find { |i| i.item_id == :metrics_explorer }.link).to include('metrics-explorer/summary')
      expect(menu_items.find do |i|
        i.item_id == :infrastructure_monitoring
      end.link).to include('infrastructure-monitoring/hosts')
      expect(menu_items.find { |i| i.item_id == :dashboard }.link).to include('dashboard')
      expect(menu_items.find { |i| i.item_id == :messaging_queues }.link).to include('messaging-queues')
      expect(menu_items.find { |i| i.item_id == :api_monitoring }.link).to include('api-monitoring/explorer')
      expect(menu_items.find { |i| i.item_id == :alerts }.link).to include('alerts')
      expect(menu_items.find { |i| i.item_id == :exceptions }.link).to include('exceptions')
      expect(menu_items.find { |i| i.item_id == :service_map }.link).to include('service-map')
      expect(menu_items.find { |i| i.item_id == :notification_channels }.link).to include('settings/channels')
      expect(menu_items.find { |i| i.item_id == :api_keys }.link).to include('api-keys')
    end
  end

  describe 'js-observability-nav CSS class' do
    include_context 'with observability sass features enabled and setting persisted'

    it 'includes js-observability-nav on iframe-navigable menu items' do
      iframe_item_ids = %i[
        services traces_explorer logs_explorer metrics_explorer
        infrastructure_monitoring dashboard messaging_queues api_monitoring
        alerts exceptions service_map notification_channels api_keys
      ]

      menu_items = observability_menu.renderable_items

      iframe_item_ids.each do |item_id|
        item = menu_items.find { |i| i.item_id == item_id }
        expect(item.container_html_options[:class]).to include('js-observability-nav'),
          "Expected #{item_id} to include js-observability-nav class"
      end
    end

    it 'does not include js-observability-nav on setup menu item' do
      item = observability_menu.renderable_items.find { |i| i.item_id == :setup }

      expect(item.container_html_options[:class]).not_to include('js-observability-nav')
    end
  end

  describe 'setup menu item title' do
    before do
      stub_feature_flags(observability_sass_features: group)
      stub_member_access_level(group, developer: user)
    end

    def setup_item
      observability_menu.renderable_items.find { |i| i.item_id == :setup }
    end

    it 'asks to enable Observability when no setting covers the group' do
      stub_observability_setting(nil)

      expect(setup_item.title).to eq(s_('Observability|Enable Observability'))
    end

    it 'shows the configuration title when the group has its own setting', :aggregate_failures do
      stub_observability_setting(own_setting)

      expect(setup_item.title).to eq(s_('Observability|Observability configuration'))
      expect(setup_item.description).to eq(s_('Observability|Set up observability'))
      expect(setup_item.library_icon).to eq('setup')
    end
  end

  describe 'subgroup covered by a parent group setting' do
    let_it_be(:parent) { build_stubbed(:group, :private) }
    let_it_be(:group) { build_stubbed(:group, :private, parent: parent) }

    let(:parent_setting) { instance_double(Observability::GroupO11ySetting, persisted?: true, group: parent, group_id: parent.id) }

    before do
      stub_feature_flags(observability_sass_features: parent)
      stub_member_access_level(group, developer: user)
      stub_observability_setting(parent_setting)
    end

    def item_ids
      observability_menu.renderable_items.map(&:item_id)
    end

    def setup_item
      observability_menu.renderable_items.find { |i| i.item_id == :setup }
    end

    context 'when the user can access the parent group' do
      before do
        stub_member_access_level(parent, developer: user)
      end

      it 'shows the full menu with the configuration title', :aggregate_failures do
        expect(item_ids).to include(:logs_explorer, :traces_explorer, :setup)
        expect(setup_item.title).to eq(s_('Observability|Observability configuration'))
      end
    end

    context 'when the user is only a member of the subgroup' do
      it 'shows only the setup item with the configuration title', :aggregate_failures do
        expect(item_ids).to eq([:setup])
        expect(setup_item.title).to eq(s_('Observability|Observability configuration'))
      end
    end

    context 'when the feature flag is enabled only for the subgroup' do
      before do
        stub_feature_flags(observability_sass_features: group)
      end

      it 'checks the flag against the group that owns the setting' do
        expect(observability_menu.configure_menu_items).to be false
      end
    end

    context 'when the subgroup has its own setting' do
      let(:subgroup_setting) { instance_double(Observability::GroupO11ySetting, persisted?: true, group: group, group_id: group.id) }

      before do
        stub_feature_flags(observability_sass_features: group)
        stub_observability_setting(subgroup_setting)
      end

      it 'uses the subgroup setting and shows the full menu', :aggregate_failures do
        expect(item_ids).to include(:logs_explorer, :setup)
        expect(setup_item.title).to eq(s_('Observability|Observability configuration'))
      end
    end
  end

  describe 'Feature Library metadata' do
    before do
      stub_feature_flags(observability_sass_features: group)
      stub_observability_setting(own_setting)
    end

    it 'gives every item a description and a unique library_icon', :aggregate_failures do
      serialized = observability_menu.renderable_items.map(&:serialize_for_super_sidebar)

      expect(serialized).to all(include(:description, :library_icon))
      icons = serialized.map { |item| item[:library_icon] }
      expect(icons).to match_array(icons.uniq)
    end
  end
end
