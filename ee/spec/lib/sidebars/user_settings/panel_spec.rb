# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::UserSettings::Panel, feature_category: :navigation do
  let(:user) { build_stubbed(:user) }

  let(:context) { Sidebars::Context.new(current_user: user, container: nil) }

  subject(:panel) { described_class.new(context) }

  it_behaves_like 'a panel with uniquely identifiable menu items'
  it_behaves_like 'a panel without placeholders'
  it_behaves_like 'a panel instantiable by the anonymous user'

  it 'adds the Memory menu after the Preferences menu' do
    menu_classes = panel.instance_variable_get(:@menus).map(&:class)
    preferences_index = menu_classes.index(Sidebars::UserSettings::Menus::PreferencesMenu)

    expect(menu_classes[preferences_index + 1]).to eq(Sidebars::UserSettings::Menus::MemoryMenu)
  end
end
