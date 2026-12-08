# frozen_string_literal: true

require 'spec_helper'

# This spec file contains agentic chat tests that run in integration with a real
# duo-workflow-service instance. The `:duo_workflow_service` tag spins up a
# duo-workflow-service instance.
#
# This spec file only runs in merge results pipelines to avoid false negatives
# that originate in version skew between GitLab Rails and DWS. In other words,
# this spec file could run in a Merge Request where the base ref doesn't have
# an API that DWS depends on.
#
# Do not reach for a shared example: that is how this grew across five files the
# first time. See https://gitlab.com/gitlab-org/gitlab/-/work_items/603605.
RSpec.describe 'Duo Chat > Agentic chat smoke test', :js, :saas, :duo_workflow_service,
  feature_category: :chat_engine do
  let_it_be(:user) { create(:user, :with_namespace) }

  before do
    sign_in(user)
  end

  describe 'streaming and tool calls' do
    let_it_be(:group) { create(:group_with_plan, :public, plan: :premium_plan) }
    let_it_be(:project) { create(:project, :public, :repository, namespace: group, developers: user) }

    include_context 'with duo features enabled and agentic chat available for group on SaaS'
    include_context 'with duo workflow service'

    before do
      stub_feature_flags(duo_tool_governance_relaxed_defaults: false)
    end

    it 'streams a response and persists an approved tool call', :aggregate_failures do
      visit project_path(project)

      open_current_thread

      tool_calls = [{
        name: "create_merge_request",
        args: {
          title: "New feature",
          project_id: project.id,
          source_branch: 'master',
          target_branch: 'feature'
        }
      }]
      agent_msg_1 = "<response>I should create a new entity<tool_calls>#{tool_calls.to_json}</tool_calls></response>"
      agent_msg_2 = "<response>Entity created</response>"
      send_message_and_wait_for_stream_finished!("<responses>#{agent_msg_1}#{agent_msg_2}</responses>")

      approve_tool_and_wait_for_stream_finished!

      within_testid('chat-component') do
        expect(page).to have_content('Approved')
        expect(page).to have_content('Entity created')
      end

      # The tool ran against the real API, so the record must exist.
      expect(::MergeRequest.exists?(title: "New feature", project_id: project.id)).to be(true)
    end
  end

  describe 'the same thread across projects' do
    include AgenticChatHelpers

    let_it_be(:group) { create(:group_with_plan, plan: :ultimate_plan) }
    let_it_be(:project_a) { create(:project, :repository, group: group) }
    let_it_be(:project_b) { create(:project, :repository, group: group) }
    let_it_be(:project_c) { create(:project, :repository, group: group) }

    before_all do
      group.add_developer(user)
    end

    include_context 'with duo features enabled and agentic chat available for group on SaaS'
    include_context 'with duo workflow service'

    it 'injects additional context per project' do
      create_rules_in_project_repository(project_a, %w[AGENTS.md .gitlab/duo/chat-rules.md])
      create_rules_in_project_repository(project_b, %w[AGENTS.md])

      # Visit project-A and create a new chat thread
      visit project_path(project_a)
      add_new_chat

      # Ask a question
      send_message_and_wait_for_stream_finished!

      # Check agent response
      within_testid('chat-history') do
        expect(page).to have_css('.duo-chat-message-complete', count: 2)
        expect(page).to have_css('.duo-chat-message-complete', text: 'Duo:')

        # Check how many included reference buttons are rendered
        expect(page).to have_css('[data-testid="chat-context-selections-title"]', count: 1)

        # Expand included reference
        expand_included_references_of_user_message_at(1) do
          # Check items inside of the included reference
          within_testid('chat-context-tokens-wrapper') do
            # Check if three items included
            expect(page).to have_css('.gl-token-content', count: 3)
            # Check if page context, AGENTS.md and chat-rules.md items were added by PageContextProvider
            expect(page).to have_css('[aria-label="Current page"]')
            expect(page).to have_css('[aria-label="AGENTS.md"]')
            expect(page).to have_css('[aria-label="chat-rules.md"]')
          end
        end
      end

      # Visit project-B and continue the conversation
      visit project_path(project_b)

      # Ask a question
      send_message_and_wait_for_stream_finished!

      # Check agent response
      within_testid('chat-history') do
        expect(page).to have_css('.duo-chat-message-complete', count: 4)
        expect(page).to have_css('.duo-chat-message-complete', text: 'Duo:', count: 2)

        # Check how many included reference buttons are rendered
        expect(page).to have_css('[data-testid="chat-context-selections-title"]', count: 2)

        # Expand included reference
        expand_included_references_of_user_message_at(2) do
          # Check items inside of the included reference
          within_testid('chat-context-tokens-wrapper') do
            # Check if three items included
            expect(page).to have_css('.gl-token-content', count: 3)
            # Check if page context and AGENTS.md items were added by PageContextProvider
            expect(page).to have_css('[aria-label="Current page"]')
            expect(page).to have_css('[aria-label="AGENTS.md"]')
            # Check if the ignore item was added for the previous chat-rules.md
            expect(page).to have_css('[aria-label="Ignore previous chat-rules.md"]')
          end
        end
      end

      # Visit project-C and continue the conversation
      visit project_path(project_c)

      # Ask a question
      send_message_and_wait_for_stream_finished!

      # Check agent response
      within_testid('chat-history') do
        expect(page).to have_css('.duo-chat-message-complete', count: 6)
        expect(page).to have_css('.duo-chat-message-complete', text: 'Duo:', count: 3)

        # Check how many included reference buttons are rendered
        expect(page).to have_css('[data-testid="chat-context-selections-title"]', count: 3)

        # Expand included reference
        expand_included_references_of_user_message_at(3) do
          # Check items inside of the included reference
          within_testid('chat-context-tokens-wrapper') do
            # Check if two items included
            expect(page).to have_css('.gl-token-content', count: 2)
            # Check if page context item was added by PageContextProvider
            expect(page).to have_css('[aria-label="Current page"]')
            # Check if the ignore item was added for the previous AGENTS.md
            expect(page).to have_css('[aria-label="Ignore previous AGENTS.md"]')
          end
        end
      end
    end
  end
end
