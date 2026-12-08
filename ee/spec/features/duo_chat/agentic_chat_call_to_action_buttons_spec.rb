# frozen_string_literal: true

require 'spec_helper'

# Buttons that open the chat panel with a canned prompt. They need a browser but
# no duo-workflow-service, because they assert only that the prompt arrives.
# Examples that need a running service live in agentic_chat_smoke_spec.rb.
RSpec.describe 'Duo Chat > Agentic chat call to action buttons', :js, :saas, feature_category: :chat_engine do
  let_it_be(:group) { create(:group_with_plan, :public, plan: :premium_plan) }
  let_it_be(:user) { create(:user, :with_namespace) }

  let_it_be(:project) { create(:project, :public, :repository, namespace: group, developers: user) }

  before do
    sign_in(user)
  end

  include_context 'with duo features enabled and agentic chat available for group on SaaS'

  # Each button is only reachable from its own page, which is why the setup
  # differs per example rather than being hoisted.
  describe 'opening the panel from a page action' do
    include_context 'with duo workflow service stubbed'

    context 'with the comments summary on an issue' do
      let(:issue) { create(:issue, project: project) }

      before do
        # `stub_licensed_features` re-stubs `License.feature_available?` from
        # scratch, dropping what the duo context stubbed. Without restating
        # `agentic_chat` the panel is unlicensed and the button never renders.
        stub_licensed_features(agentic_chat: true, summarize_comments: true)

        add_on_purchase = create(:gitlab_subscription_add_on_purchase, :duo_enterprise, namespace: group)
        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: add_on_purchase)
      end

      it 'summarizes the issue with the Planner agent' do
        visit project_work_item_path(project, issue)

        within(".work-item-notes") do
          # Gated on a duoChatAvailable query, so it outlasts the 10s local
          # default. CI's default is already 30s.
          expect(page).to have_button('View summary', wait: 30)
          click_button('View summary')
        end

        within_testid('chat-history') do
          expect(page).to have_css('.duo-chat-message', text: 'Summarize the comments on this issue.')
        end

        within_testid('content-container-subtitle') do
          planner_agent = Ai::FoundationalChatAgentsDefinitions::ITEMS.find { |a| a[:reference] == 'duo_planner' }
          expect(page).to have_text(planner_agent[:name])
        end
      end
    end

    context 'with a failed job' do
      let(:pipeline) { create(:ci_pipeline, project: project) }
      let(:job) { create(:ci_build, :trace_artifact, :failed, pipeline: pipeline) }

      before do
        add_on_purchase = create(:gitlab_subscription_add_on_purchase, :duo_enterprise, namespace: group)
        create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: add_on_purchase)
      end

      it 'troubleshoots the failure' do
        visit project_job_path(project, job)

        find_by_testid('rca-duo-button').click

        within_testid('chat-history') do
          expect(page).to have_css('.duo-chat-message', text: 'Troubleshoot this broken pipeline.')
        end
      end
    end

    context 'with a selection on a blob page' do
      let(:file_path) { 'file-a' }

      before do
        project.repository.commit_files(
          user,
          branch_name: project.default_branch,
          message: 'Add a file',
          actions: [{ action: :create, file_path: file_path, content: 'foobar' }]
        )
      end

      it 'explains the selected code' do
        visit project_blob_path(project, File.join(project.default_branch, file_path))

        select_element('code[data-testid="content"]')

        click_button('What does the selected code mean?')

        within_testid('chat-history') do
          expect(page).to have_css('.duo-chat-message', text: 'Explain this code.')
        end
      end
    end
  end
end
