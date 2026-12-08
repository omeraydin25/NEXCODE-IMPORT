# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Notes::ResolveService, feature_category: :team_planning do
  let(:merge_request) { create(:merge_request) }
  let(:note) { create(:diff_note_on_merge_request, noteable: merge_request, project: merge_request.project) }
  let(:user) { merge_request.author }

  describe '#execute' do
    it "resolves the note" do
      described_class.new(merge_request.project, user).execute(note)
      note.reload

      expect(note.resolved?).to be true
      expect(note.resolved_by).to eq(user)
    end

    context "when the user is throttled" do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:discussions_resolve, hash_including(scope: { user: user })).and_return(true)
      end

      it "raises an error without resolving the note" do
        expect { described_class.new(merge_request.project, user).execute(note) }
          .to raise_error(RateLimitedService::RateLimitedError)
        expect(note.reload).not_to be_resolved
      end
    end

    context "when the note is already resolved" do
      before do
        note.resolve!(user)
      end

      it "does not send notifications" do
        expect(MergeRequests::ResolvedDiscussionNotificationService).not_to receive(:new)

        described_class.new(merge_request.project, user).execute(note)
      end
    end

    context "when noteable is not a MergeRequest" do
      let(:note) { create(:discussion_note_on_issue, project: merge_request.project, author: user) }

      it "sends notifications if all discussions are resolved" do
        expect(MergeRequests::ResolvedDiscussionNotificationService)
          .not_to receive(:new)

        described_class.new(merge_request.project, user).execute(note)
      end
    end

    context "when noteable is a MergeRequest" do
      it "sends notifications if all discussions are resolved" do
        expect_next_instance_of(MergeRequests::ResolvedDiscussionNotificationService) do |instance|
          expect(instance).to receive(:execute).with(merge_request)
        end

        described_class.new(merge_request.project, user).execute(note)
      end
    end

    context "when the merge request is set to auto-merge" do
      let(:merge_request) { create(:merge_request, :merge_when_checks_pass) }

      it "publishes the discussions resolved event when the last thread is resolved" do
        expect { described_class.new(merge_request.project, user).execute(note) }
          .to publish_event(MergeRequests::DiscussionsResolvedEvent)
          .with(current_user_id: user.id, merge_request_id: merge_request.id)
      end

      context "when another thread is still unresolved" do
        before do
          create(:diff_note_on_merge_request, noteable: merge_request, project: merge_request.project)
        end

        it "does not publish the discussions resolved event" do
          expect { described_class.new(merge_request.project, user).execute(note) }
            .not_to publish_event(MergeRequests::DiscussionsResolvedEvent)
        end
      end
    end

    context 'when the note is a reply in a thread with another unresolved note' do
      let!(:first_note) do
        create(:diff_note_on_merge_request, noteable: merge_request, project: merge_request.project)
      end

      let(:note) do
        create(:diff_note_on_merge_request, noteable: merge_request, project: merge_request.project,
          in_reply_to: first_note)
      end

      subject(:execute) { described_class.new(merge_request.project, user).execute(note) }

      it 'resolves the whole thread' do
        execute

        expect(note).to be_resolved
        expect(first_note.reload).to be_resolved
        expect(first_note.resolved_by).to eq(user)
      end

      it 'refreshes the merge status, as a thread resolve does' do
        expect(GraphqlTriggers).to receive(:merge_request_merge_status_updated).with(merge_request).at_least(:once)

        execute
      end

      it 'counts once against the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

        execute

        expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
          .with(:discussions_resolve, hash_including(scope: { user: user })).once
      end

      context 'when the user can resolve the note but not the thread' do
        let(:reporter) { create(:user, reporter_of: merge_request.project) }

        let(:note) do
          create(:diff_note_on_merge_request, noteable: merge_request, project: merge_request.project,
            in_reply_to: first_note, author: reporter)
        end

        it 'raises an access error without resolving anything' do
          expect { described_class.new(merge_request.project, reporter).execute(note) }
            .to raise_error(Gitlab::Access::AccessDeniedError)

          expect(note.reload).not_to be_resolved
          expect(first_note.reload).not_to be_resolved
        end
      end

      context 'when resolve_note_resolves_thread is disabled' do
        before do
          stub_feature_flags(resolve_note_resolves_thread: false)
        end

        it 'resolves only the note' do
          execute

          expect(note.reload).to be_resolved
          expect(first_note.reload).not_to be_resolved
        end
      end
    end
  end
end
