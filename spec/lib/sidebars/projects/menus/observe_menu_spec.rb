# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Projects::Menus::ObserveMenu, feature_category: :observability do
  let_it_be(:user) { build_stubbed(:user) }
  let_it_be(:group) { build_stubbed(:group) }
  let_it_be(:project) { build_stubbed(:project, group: group) }
  let(:context) do
    Sidebars::Projects::Context.new(current_user: user, container: project, show_cluster_hint: true)
  end

  subject(:observe_menu) { described_class.new(context) }

  shared_context 'with observability enabled and setting persisted' do
    before do
      stub_feature_flags(observability_sass_features: project.group)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(user, :read_observability_portal, project.group)
        .and_return(true)
      allow(Observability::GroupO11ySetting).to receive(:observability_setting_for)
        .with(project)
        .and_return(instance_double(Observability::GroupO11ySetting, persisted?: true, group: group,
          group_id: group.id))
      observe_menu.configure_menu_items
    end
  end

  describe '#configure_menu_items' do
    context 'when observability is fully enabled' do
      before do
        stub_feature_flags(observability_sass_features: project.group)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?)
          .with(user, :read_observability_portal, project.group)
          .and_return(true)
      end

      context 'when observability setting is persisted' do
        before do
          allow(Observability::GroupO11ySetting).to receive(:observability_setting_for)
            .with(project)
            .and_return(instance_double(Observability::GroupO11ySetting, persisted?: true, group: group,
              group_id: group.id))
        end

        it 'adds all observability menu items plus setup' do
          expected_items = [
            :logs_explorer, :traces_explorer, :metrics_explorer,
            :infrastructure_monitoring, :services, :observability_dashboard,
            :observability_alerts, :exceptions, :service_map,
            :messaging_queues, :api_monitoring, :notification_channels,
            :api_keys, :setup
          ]

          expect(observe_menu.renderable_items.map(&:item_id)).to eq(expected_items)
        end
      end

      context 'when observability setting is not persisted' do
        before do
          allow(Observability::GroupO11ySetting).to receive(:observability_setting_for)
            .with(project)
            .and_return(nil)
        end

        it 'adds only the setup menu item' do
          expect(observe_menu.renderable_items.map(&:item_id)).to eq([:setup])
        end
      end
    end

    shared_examples 'returns false for configure_menu_items' do
      it 'returns false' do
        expect(observe_menu.configure_menu_items).to be false
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(observability_sass_features: false)
      end

      it_behaves_like 'returns false for configure_menu_items'
    end

    context 'when user does not have permission' do
      before do
        stub_feature_flags(observability_sass_features: project.group)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?)
          .with(user, :read_observability_portal, project.group)
          .and_return(false)
      end

      it_behaves_like 'returns false for configure_menu_items'
    end

    context 'when user is not logged in' do
      let(:user) { nil }

      it_behaves_like 'returns false for configure_menu_items'
    end

    context 'when project does not belong to a group' do
      let_it_be(:project) { build_stubbed(:project) }

      let(:can_enable) { true }
      let(:setting) { nil }
      let(:item_ids) { observe_menu.renderable_items.map(&:item_id) }

      before do
        stub_feature_flags(observability_saas_features_user_namespace: project.root_namespace)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?)
          .with(user, :read_observability_portal, project)
          .and_return(true)
        allow(Ability).to receive(:allowed?)
          .with(user, :create_observability_access_request, project)
          .and_return(can_enable)
        allow(Observability::GroupO11ySetting).to receive(:observability_setting_for)
          .with(project)
          .and_return(setting)
      end

      it 'renders the menu' do
        expect(observe_menu.configure_menu_items).to be true
      end

      context 'when observability is not enabled' do
        context 'when the user can enable it' do
          it 'shows only the Enable Observability item' do
            expect(item_ids).to eq([:setup])
            expect(observe_menu.renderable_items.first.title).to eq(s_('Observability|Enable Observability'))
          end
        end

        context 'when the user cannot enable it' do
          let(:can_enable) { false }

          it 'does not render the menu' do
            expect(item_ids).to be_empty
            expect(observe_menu.render?).to be false
          end
        end
      end

      context 'when observability is enabled and the user cannot enable it' do
        let(:can_enable) { false }
        let(:setting) do
          instance_double(Observability::GroupO11ySetting, persisted?: true, group: nil,
            group_id: project.namespace_id)
        end

        it 'shows the data items and the configuration item' do
          expect(item_ids).to include(:logs_explorer, :setup)
        end
      end

      context 'when feature flag is disabled' do
        before do
          stub_feature_flags(observability_saas_features_user_namespace: false)
        end

        it_behaves_like 'returns false for configure_menu_items'
      end

      context 'when user does not have permission' do
        before do
          allow(Ability).to receive(:allowed?)
            .with(user, :read_observability_portal, project)
            .and_return(false)
        end

        it_behaves_like 'returns false for configure_menu_items'
      end
    end
  end

  describe 'setup menu item title' do
    before do
      stub_feature_flags(observability_sass_features: project.group)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(user, :read_observability_portal, project.group)
        .and_return(true)
    end

    def setup_item
      observe_menu.renderable_items.find { |i| i.item_id == :setup }
    end

    it 'asks to enable Observability when no setting covers the project' do
      allow(Observability::GroupO11ySetting).to receive(:observability_setting_for).with(project).and_return(nil)

      expect(setup_item.title).to eq(s_('Observability|Enable Observability'))
    end

    it 'shows the configuration title when a setting covers the project', :aggregate_failures do
      allow(Observability::GroupO11ySetting).to receive(:observability_setting_for).with(project)
        .and_return(instance_double(Observability::GroupO11ySetting, persisted?: true, group: group,
          group_id: group.id))

      expect(setup_item.title).to eq(s_('Observability|Observability configuration'))
      expect(setup_item.description).to eq(s_('Observability|Set up observability'))
      expect(setup_item.library_icon).to eq('setup')
    end
  end

  describe 'project in a subgroup covered by a parent group setting' do
    let_it_be(:parent) { build_stubbed(:group) }
    let_it_be(:group) { build_stubbed(:group, parent: parent) }
    let_it_be(:project) { build_stubbed(:project, group: group) }

    before do
      stub_feature_flags(observability_sass_features: project.group)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(user, :read_observability_portal, group)
        .and_return(true)
      allow(Observability::GroupO11ySetting).to receive(:observability_setting_for).with(project)
        .and_return(instance_double(Observability::GroupO11ySetting, persisted?: true, group: parent,
          group_id: parent.id))
    end

    def item_ids
      observe_menu.renderable_items.map(&:item_id)
    end

    it 'shows the full menu to users who can access the parent group' do
      allow(Ability).to receive(:allowed?)
        .with(user, :read_observability_portal, parent)
        .and_return(true)

      expect(item_ids).to include(:logs_explorer, :setup)
    end

    it 'shows only the setup item to users without access to the parent group', :aggregate_failures do
      allow(Ability).to receive(:allowed?)
        .with(user, :read_observability_portal, parent)
        .and_return(false)

      expect(item_ids).to eq([:setup])
      expect(observe_menu.renderable_items.first.title).to eq(s_('Observability|Observability configuration'))
    end
  end

  describe 'menu metadata' do
    it 'has the correct title, icon, active routes, and container options', :aggregate_failures do
      expect(observe_menu.title).to eq 'Observe'
      expect(observe_menu.sprite_icon).to eq 'eye'
      expect(observe_menu.active_routes).to eq({ controller: 'projects/observability' })
      expect(observe_menu.extra_container_html_options).to eq({ class: 'shortcuts-observability' })
    end
  end

  describe '#link' do
    include_context 'with observability enabled and setting persisted'

    it 'returns the logs explorer link' do
      expect(observe_menu.link).to eq(observe_menu.send(:logs_explorer_menu_item).link)
    end

    context 'when logs_explorer_menu_item does not render' do
      before do
        allow(observe_menu).to receive(:logs_explorer_menu_item)
          .and_return(instance_double(::Sidebars::MenuItem, render?: false))
      end

      it 'returns nil' do
        expect(observe_menu.link).to be_nil
      end
    end
  end

  describe '#serialize_as_menu_item_args' do
    it 'returns nil' do
      expect(observe_menu.serialize_as_menu_item_args).to be_nil
    end
  end

  describe 'menu items' do
    include_context 'with observability enabled and setting persisted'

    using RSpec::Parameterized::TableSyntax

    where(:item_id, :expected_link_fragment, :has_js_nav_class, :expected_icon) do
      :logs_explorer             | 'logs/logs-explorer'              | true  | 'log'
      :traces_explorer           | 'traces-explorer'                 | true  | 'traces'
      :metrics_explorer          | 'metrics-explorer/summary'        | true  | 'metrics'
      :infrastructure_monitoring | 'infrastructure-monitoring/hosts' | true  | 'infrastructure'
      :services                  | 'services'                        | true  | 'services'
      :observability_dashboard   | 'dashboard'                       | true  | 'dashboard'
      :observability_alerts      | 'alerts'                          | true  | 'warning'
      :exceptions                | 'exceptions'                      | true  | 'exception'
      :service_map               | 'service-map'                     | true  | 'service-map'
      :messaging_queues          | 'messaging-queues'                | true  | 'messaging-queues'
      :api_monitoring            | 'api-monitoring/explorer'         | true  | 'api'
      :notification_channels     | 'settings/channels'               | true  | 'notification-channels'
      :api_keys                  | 'api-keys'                        | true  | 'key'
      :setup                     | 'setup'                           | false | 'setup'
    end

    with_them do
      it 'has the correct link, icon, and js-observability-nav class', :aggregate_failures do
        item = observe_menu.renderable_items.find { |i| i.item_id == item_id }

        expect(item.link).to include(expected_link_fragment)
        expect(item.library_icon).to eq(expected_icon)

        if has_js_nav_class
          expect(item.container_html_options[:class]).to include('js-observability-nav')
        else
          expect(item.container_html_options[:class]).not_to include('js-observability-nav')
        end
      end
    end
  end
end
