# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::DuoCodeReviewChatWorker, feature_category: :dap_code_review do
  subject(:worker) { described_class.new }

  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:duo_code_review_bot) { ::Users::Internal.in_organization(project.organization_id).duo_code_review_bot }

  let(:note_type) { :diff_note_on_merge_request }
  let(:note_content) { "@#{duo_code_review_bot.username} Hello!" }

  let!(:first_discussion_note) do
    create(
      note_type,
      noteable: merge_request,
      project: project,
      author: duo_code_review_bot,
      note: 'This is a review comment from GitLab Duo'
    )
  end

  let!(:excluded_note) do
    create(
      note_type,
      noteable: merge_request,
      project: project,
      discussion_id: first_discussion_note.discussion_id,
      note: 'I am not mentioning GitLab Duo so I should be excluded'
    )
  end

  let(:note) do
    create(
      note_type,
      noteable: merge_request,
      project: project,
      discussion_id: first_discussion_note.discussion_id,
      note: note_content
    )
  end

  describe '#perform' do
    let(:legacy_chat_handler) { instance_double(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler) }

    before do
      allow(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler)
        .to receive(:new).with(note).and_return(legacy_chat_handler)
      allow(legacy_chat_handler).to receive(:execute)
    end

    shared_examples 'delegating to LegacyChatHandler' do
      it 'delegates to LegacyChatHandler' do
        expect(legacy_chat_handler).to receive(:execute)

        worker.perform(note.id)
      end
    end

    context 'when intent is empty' do
      before do
        stub_intent(nil)
      end

      it_behaves_like 'delegating to LegacyChatHandler'
    end

    context 'when note cannot be found' do
      it 'does not create note' do
        expect(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler).not_to receive(:new)
        expect(Notes::CreateService).not_to receive(:new)

        worker.perform(note.id + 1)
      end
    end

    context 'when note does not mention GitLab Duo' do
      let(:note_content) { 'Hello' }

      it 'does not create note' do
        expect(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler).not_to receive(:new)
        expect(Notes::CreateService).not_to receive(:new)

        worker.perform(note.id)
      end
    end

    context 'when the handler raises an error' do
      let(:error_note) do
        s_("DuoCodeReview|I encountered some problems while responding to your query. Please try again later.")
      end

      before do
        stub_intent(nil)
        allow(legacy_chat_handler).to receive(:execute).and_raise('error')
      end

      it 'tracks the error and creates an error note', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(an_instance_of(RuntimeError))

        expect(Notes::CreateService)
          .to receive(:new)
          .with(
            project,
            duo_code_review_bot,
            hash_including(
              noteable: merge_request,
              note: error_note,
              in_reply_to_discussion_id: note.discussion_id,
              type: note.type
            )
          )
          .and_call_original

        worker.perform(note.id)
      end
    end

    context 'when intent is code_review_request' do
      before do
        stub_intent(described_class::CODE_REVIEW_REQUEST_INTENT)
      end

      it 'delegates to CodeReviewHandler and does not run the chat flow' do
        handler = instance_double(::Ai::DuoWorkflows::CodeReview::Mention::CodeReviewHandler, execute: nil)
        expect(::Ai::DuoWorkflows::CodeReview::Mention::CodeReviewHandler)
          .to receive(:new).with(note).and_return(handler)
        expect(handler).to receive(:execute)
        expect(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler).not_to receive(:new)

        worker.perform(note.id)
      end
    end

    describe 'routing of assistant_flow and unknown intents' do
      let(:dap_mode) { true }

      before do
        stub_intent(intent)
        allow(::Gitlab::Duo::CodeReview).to receive(:dap?)
          .with(user: note.author, container: project)
          .and_return(dap_mode)
      end

      shared_examples 'delegating to AssistantFlowHandler' do
        it 'delegates to AssistantFlowHandler and not to LegacyChatHandler', :aggregate_failures do
          handler = instance_double(::Ai::DuoWorkflows::CodeReview::Mention::AssistantFlowHandler)
          expect(::Ai::DuoWorkflows::CodeReview::Mention::AssistantFlowHandler)
            .to receive(:new).with(note).and_return(handler)
          expect(handler).to receive(:execute)
          expect(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler).not_to receive(:new)

          worker.perform(note.id)
        end
      end

      shared_examples 'delegating to LegacyChatHandler only' do
        it 'delegates to LegacyChatHandler and not to AssistantFlowHandler', :aggregate_failures do
          expect(::Ai::DuoWorkflows::CodeReview::Mention::AssistantFlowHandler).not_to receive(:new)
          expect(legacy_chat_handler).to receive(:execute)

          worker.perform(note.id)
        end
      end

      where(:intent) { [described_class::ASSISTANT_FLOW_INTENT, nil, '', 'write_actions', 'unknown'] }

      with_them do
        it_behaves_like 'delegating to AssistantFlowHandler'

        context 'when the mode is not dap' do
          let(:dap_mode) { false }

          it_behaves_like 'delegating to LegacyChatHandler only'
        end
      end

      context 'when duo_mention_dap_assistant_flow_fallback is disabled' do
        before do
          stub_feature_flags(duo_mention_dap_assistant_flow_fallback: false)
        end

        context 'when intent is assistant_flow' do
          let(:intent) { described_class::ASSISTANT_FLOW_INTENT }

          it_behaves_like 'delegating to AssistantFlowHandler'

          context 'when the mode is not dap' do
            let(:dap_mode) { false }

            it_behaves_like 'delegating to LegacyChatHandler only'
          end
        end

        where(:intent) { [nil, '', 'write_actions', 'unknown'] }

        with_them do
          it_behaves_like 'delegating to LegacyChatHandler only'
        end
      end
    end

    describe 'intent classification inputs' do
      let(:classifier) do
        instance_double(
          ::Gitlab::Llm::AiGateway::Completions::ClassifyCodeReviewMentionIntent,
          execute: { ai_message: instance_double(::Gitlab::Llm::AiMessage, content: described_class::CODE_REVIEW_REQUEST_INTENT) }
        )
      end

      let(:code_review_handler) { instance_double(::Ai::DuoWorkflows::CodeReview::Mention::CodeReviewHandler) }

      before do
        allow(::Ai::DuoWorkflows::CodeReview::Mention::CodeReviewHandler)
          .to receive(:new).and_return(code_review_handler)
        allow(code_review_handler).to receive(:execute)
      end

      it 'sends the message and the review context of the mention' do
        expect(::Gitlab::Llm::AiGateway::Completions::ClassifyCodeReviewMentionIntent)
          .to receive(:new)
          .with(
            anything,
            nil,
            {
              message: 'Hello!',
              intent_context: {
                thread: "<message author=\"GitLabDuo\">\nThis is a review comment from GitLab Duo\n</message>\n" \
                  "<message author=\"@#{excluded_note.author.username}\">\n#{excluded_note.note}\n</message>",
                thread_started_by_duo_review: true,
                duo_review_state: 'not_reviewer'
              }
            }
          )
          .and_return(classifier)

        worker.perform(note.id)
      end
    end

    context 'when intent classification raises an error' do
      before do
        allow_next_instance_of(::Gitlab::Llm::AiGateway::Completions::ClassifyCodeReviewMentionIntent) do |classifier|
          allow(classifier).to receive(:execute).and_raise(StandardError, 'LLM timeout')
        end
      end

      it 'tracks the classification error and falls back to LegacyChatHandler', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(an_instance_of(StandardError))
        expect(legacy_chat_handler).to receive(:execute)

        worker.perform(note.id)
      end
    end

    describe 'event tracking' do
      it 'tracks mention event when a note mentions GitLab Duo' do
        note_with_mention = create(
          :note,
          project: project,
          noteable: merge_request,
          note: "@#{duo_code_review_bot.username} can you review this?"
        )

        allow(worker).to receive(:classify_intent).and_return(nil)
        allow(::Ai::DuoWorkflows::CodeReview::Mention::LegacyChatHandler)
          .to receive(:new).with(note_with_mention).and_return(legacy_chat_handler)

        expect { worker.perform(note_with_mention.id) }
          .to trigger_internal_events('mention_gitlabduo_in_mr_comment')
          .with(user: note_with_mention.author, project: note_with_mention.project)
          .and increment_usage_metrics('counts.count_total_mention_gitlabduo_in_mr_comment')
      end
    end
  end

  def stub_intent(intent)
    allow_next_instance_of(described_class) do |worker|
      allow(worker).to receive(:classify_intent).and_return(intent)
    end
  end
end
