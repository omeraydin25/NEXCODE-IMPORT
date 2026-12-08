# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApprovalWrappedAnyApproverRule, feature_category: :code_review_workflow do
  let(:merge_request) { create(:merge_request) }

  let(:rule) do
    create(:any_approver_rule, merge_request: merge_request, approvals_required: 2)
  end

  let(:approver1) { create(:user) }
  let(:approver2) { create(:user) }

  before do
    create(:approval, merge_request: merge_request, user: approver1)
    create(:approval, merge_request: merge_request, user: approver2)
  end

  subject { described_class.new(merge_request, rule) }

  describe '#approvals_approvers' do
    it 'contains every approved user' do
      expect(subject.approved_approvers).to contain_exactly(approver1, approver2)
    end

    context 'when an author and a committer approved' do
      before do
        merge_request.project.update!(
          merge_requests_author_approval: false,
          merge_requests_disable_committers_approval: true
        )

        create(:approval, merge_request: merge_request, user: merge_request.author)

        committer = create(:user, username: 'commiter')
        create(:approval, merge_request: merge_request, user: committer)
        committer_users = User.id_in(committer.id)
        allow(merge_request).to receive_messages(
          committers: committer_users,
          committers_to_filter_from_approvers: committer_users,
          committer_ids_to_filter_from_approvers: committer_users.select(:id)
        )
      end

      it 'does not contain an author' do
        expect(subject.approved_approvers).to contain_exactly(approver1, approver2)
      end
    end

    context 'when a Duo code review bot approved' do
      let_it_be(:review_bot) { create(:user, :duo_code_review_bot) }

      before do
        create(:approval, merge_request: merge_request, user: review_bot)
      end

      context 'when bot approvals count' do
        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:approval_counts_available?)
            .with(merge_request.project).and_return(true)
        end

        it 'counts the bot approval alongside human approvals' do
          expect(subject.approved_approvers).to contain_exactly(approver1, approver2, review_bot)
        end
      end

      context 'when bot approvals do not count' do
        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:approval_counts_available?)
            .with(merge_request.project).and_return(false)
        end

        it 'excludes the bot approval but keeps human approvals' do
          expect(subject.approved_approvers).to contain_exactly(approver1, approver2)
        end

        it 'excludes the bot without re-querying already loaded approvers' do
          merge_request.approved_by_users.load

          recorder = ActiveRecord::QueryRecorder.new { subject.approved_approvers }

          expect(recorder.log.grep(/user_type/)).to be_empty
          expect(subject.approved_approvers).to contain_exactly(approver1, approver2)
        end
      end
    end
  end

  it '#approved?' do
    expect(subject.approved?).to be(true)
  end

  describe "#commented_approvers" do
    it "returns an array" do
      expect(subject.commented_approvers).to be_an(Array)
    end

    it "returns an array of approvers who have commented" do
      create(:note, project: merge_request.project, noteable: merge_request, author: approver1)
      create(:system_note, project: merge_request.project, noteable: merge_request, author: approver2)

      allow(merge_request).to receive(:eligible_for_approval_by?).and_return(true)

      expect(subject.commented_approvers).to include(approver1)
      expect(subject.commented_approvers).not_to include(approver2)
    end
  end
end
