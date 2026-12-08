# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Sessions drawer', :js, feature_category: :agent_observability do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:workflow) do
    create(:duo_workflows_workflow, :plan_approval_required,
      project: project, user: user, title: 'Roll out API rate limiting', environment: :web)
  end

  # All three wait for input but sit outside the inbox's "Needs a decision"
  # rule: idle CLI and IDE sessions are answered where they run, and a
  # session past the 30-day retention window is gone from the inbox.
  let_it_be(:idle_cli_workflow) do
    create(:duo_workflows_workflow, :duo_cli, :input_required,
      project: project, user: user, title: 'Refactor the auth helpers')
  end

  let_it_be(:idle_ide_workflow) do
    create(:duo_workflows_workflow, :input_required,
      project: project, user: user, title: 'Explain the retry helper', environment: :ide,
      source_type: :ide_extension)
  end

  let_it_be(:stale_workflow) do
    create(:duo_workflows_workflow, :input_required,
      project: project, user: user, title: 'Archive old pipelines', environment: :web,
      updated_at: 31.days.ago)
  end

  before_all do
    project.add_developer(user)
    project.project_setting.update!(duo_remote_flows_enabled: true, duo_features_enabled: true)
  end

  before do
    stub_licensed_features(ai_workflows: true)
    allow(::Ai::DuoWorkflow).to receive(:enabled?).and_return(true)
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)

    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :read_duo_workflow, anything).and_return(true)
    allow(Ability).to receive(:allowed?).with(user, :duo_workflow, anything).and_return(true)

    allow_next_instance_of(::Ai::UsageQuotaService) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success)
    end

    # The drawer shows where the Duo panel shows its session inbox: wherever
    # the panel is entitled and Duo Agent Platform is on (its Sessions tab).
    allow(::Ai::AmazonQ).to receive(:enabled?).and_return(false)
    allow_next_instance_of(::Gitlab::Llm::DuoChat) do |instance|
      allow(instance).to receive_messages(
        show_duo_entry_point?: true,
        enabled_for_container?: true,
        agentic_mode_available?: true,
        classic_chat_available?: false,
        credits_available?: true,
        usage_billing_forbidden?: false,
        chat_disabled_reason: nil
      )
    end

    sign_in(user)
  end

  context 'when the Duo panel shows its session inbox' do
    before do
      visit root_path
    end

    it 'counts sessions needing a decision on the topbar button' do
      expect(page).to have_testid('super-topbar-skip-to')

      within_testid('topbar-sessions-button') do
        expect(page).to have_testid('topbar-sessions-count', exact_text: '1')
      end
    end

    it 'counts the same sessions as the Needs a decision tab' do
      find_by_testid('topbar-sessions-button').click

      within_testid('extended-drawer') do
        expect(page).to have_testid('needs-decision-tab-badge', exact_text: '1')
      end

      expect(page).to have_testid('topbar-sessions-count', exact_text: '1')
    end

    it 'opens the session inbox in the drawer and closes with Escape' do
      find_by_testid('topbar-sessions-button').click

      within_testid('extended-drawer') do
        expect(page).to have_testid('agent-session-inbox')
        expect(page).to have_text('Roll out API rate limiting')
      end

      expect(page).to be_axe_clean.within_testid('extended-drawer')

      send_keys(:escape)

      expect(page).to have_no_testid('extended-drawer')
    end

    it 'expands to show the selected session beside the inbox' do
      find_by_testid('topbar-sessions-button').click

      within_testid('extended-drawer') do
        click_link 'Roll out API rate limiting'

        within_testid('extended-drawer-secondary') do
          expect(page).to have_testid('agent-flow-page-title', text: 'Roll out API rate limiting')
        end

        expect(page).to be_axe_clean.within_testid('extended-drawer-secondary')

        click_button _('Collapse to drawer')

        expect(page).to have_no_testid('extended-drawer-secondary')
      end
    end
  end

  context 'when Duo Agent Platform is unavailable' do
    before do
      allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).and_return(false)
      visit root_path
    end

    it 'does not render the topbar button' do
      expect(page).to have_testid('super-topbar-skip-to')
      expect(page).to have_no_testid('topbar-sessions-button')
    end
  end

  # Disabled state in one self-contained context, so deleting the flag later
  # deletes exactly this block.
  context 'when sdlc_sessions_drawer is disabled' do
    before do
      stub_feature_flags(sdlc_sessions_drawer: false)
      visit root_path
    end

    it 'does not render the topbar button' do
      expect(page).to have_testid('super-topbar-skip-to')
      expect(page).to have_no_testid('topbar-sessions-button')
    end
  end
end
