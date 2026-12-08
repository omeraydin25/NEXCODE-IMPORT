# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'groups/show', feature_category: :activation do
  let_it_be(:group) { create(:group, description: 'Our core products') } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- real organization association is required here

  before do
    assign(:group, group)
    allow(view).to receive(:show_trial_first_steps_checklist?).with(group).and_return(true)
  end

  it 'renders the trial first-steps checklist mount point instead of the group information sidebar' do
    render

    sidebar = Capybara.string(rendered).find("[data-testid='detail-layout-sidebar']")
    mount_point = sidebar.find('#js-trial-first-steps-checklist')

    expect(sidebar['aria-label']).to eq('Get started with your trial')
    expect(Gitlab::Json::SafeParser.parse(mount_point['data-view-model']))
      .to eq('groupId' => group.id, 'dismissFeatureName' => 'trial_first_steps_checklist')
    expect(rendered).to have_no_css('[data-testid="group-page-sidebar"]')
    expect(rendered).to have_no_text('Our core products')
  end
end
