# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DuoChatPanel::TrialPendingComponent, :aggregate_failures, feature_category: :duo_chat do
  subject(:component) { render_inline(described_class.new) && page }

  it 'renders the #duo-chat-panel.duo-chat-panel element' do
    is_expected.to have_css('#duo-chat-panel.duo-chat-panel')
    is_expected.to have_testid('duo-chat-panel-trial-pending')
  end

  it 'sets the trial-pending data attribute' do
    is_expected.to have_css('#duo-chat-panel[data-trial-pending="true"]')
  end

  it 'does not auto expand the panel' do
    is_expected.to have_css('#duo-chat-panel[data-auto-expand="false"]')
  end
end
