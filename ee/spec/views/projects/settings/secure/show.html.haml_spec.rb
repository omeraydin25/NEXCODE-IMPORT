# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'projects/settings/secure/show.html.haml', feature_category: :ai_governance do
  let_it_be(:project) { build_stubbed(:project) }
  let_it_be(:user) { build_stubbed(:user) }

  before do
    assign(:project, project)
    allow(view).to receive_messages(current_user: user, breadcrumb_title: nil, page_title: nil,
      project_ai_governance_settings_data: { update_path: '/ai_governance' })
  end

  it 'sets "Secure" as page and breadcrumb title' do
    render

    expect(view).to have_received(:page_title).with(s_('ProjectSettings|Secure'))
    expect(view).to have_received(:breadcrumb_title).with(s_('ProjectSettings|Secure'))
  end

  it 'renders the AI Governance section with the billing alert and the mount point', :aggregate_failures do
    render

    expect(rendered).to have_css('#js-ai-governance-settings[data-update-path="/ai_governance"]')
    expect(rendered).to have_css('[data-testid="ai-governance-billing-alert"]')
    expect(rendered).to have_text(s_('AiGovernance|Control AI Governance for this project.'))
  end
end
