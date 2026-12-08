# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::UserSettings::Menus::MemoryMenu, feature_category: :duo_agent_platform do
  it_behaves_like 'User settings menu',
    link: '/-/user_settings/memory',
    title: s_('DuoUserMemory|Memory'),
    icon: 'bookmark',
    active_routes: { controller: :memory }

  describe '#render?' do
    let(:user) { build_stubbed(:user) }
    let(:context) { Sidebars::Context.new(current_user: user, container: nil) }

    subject(:menu) { described_class.new(context) }

    where(available: [true, false])

    with_them do
      it 'follows the Memory page access check' do
        allow(::Ai::UserMemory::SettingsPage).to receive(:available_for?).with(user).and_return(available)

        expect(menu.render?).to be(available)
      end
    end
  end
end
