# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Duo home sessions feed', :js, feature_category: :navigation do
  let_it_be(:user) { create(:user) }

  before do
    # Stub the gate, not the ability: a real Duo entitlement drags the AI panel through its licensing chain.
    allow_next_instance_of(DashboardController) do |controller|
      allow(controller).to receive(:helpers).and_wrap_original do |original|
        original.call.tap do |helpers_proxy|
          allow(helpers_proxy).to receive(:duo_home_available?).and_return(true)
        end
      end
    end
    sign_in(user)
  end

  it 'leaves the feed out for a user with no session that needs them' do
    visit duo_home_dashboard_path

    expect(page).to have_testid('duo-home-column')
    expect(page).to have_no_testid('focus-carousel', visible: :visible)

    expect(page).to be_axe_clean.within_testid('duo-home-column')
  end

  context 'with sessions in the feed' do
    let_it_be(:project) { create(:project, developers: user) }

    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(anything, :read_duo_workflow, anything).and_return(true)
      create(:duo_workflows_workflow, :input_required, user: user, project: project, environment: :web)
      create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
        environment: :web)
      create(:duo_workflows_workflow, :running, user: user, project: project, environment: :web)
    end

    it 'shows only the sessions that need the user, accessibly' do
      visit duo_home_dashboard_path

      expect(page).to have_testid('focus-carousel-focus')
      expect(page).to have_text('1 of 2')

      expect(page).to be_axe_clean.within_testid('duo-home-column')
    end
  end

  context 'with agentic chat available', :saas do
    let_it_be(:group) { create(:group_with_plan, plan: :premium_plan, developers: user) }

    include_context 'with duo features enabled and agentic chat available for group on SaaS'
    include_context 'with duo workflow service stubbed'

    it 'mounts the embedded chat' do
      visit duo_home_dashboard_path

      within_testid('duo-home-embedded-chat') do
        expect(page).to have_field(placeholder: s_('DuoHome|What would you like to work on?'))
      end
    end
  end
end
