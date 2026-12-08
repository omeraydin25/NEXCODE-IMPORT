# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Repositories::WorkItems::RemoveReviewApprovalService, feature_category: :importers do
  let_it_be(:repository) { create(:import_sync_repository, :oauth) }
  let_it_be(:project) { repository.project }
  let_it_be(:approver) { create(:user) }
  let_it_be(:other_approver) { create(:user) }

  let(:client) { instance_double(Gitlab::GithubImport::Client) }
  let(:author) { Gitlab::GithubImport::Representation::User.new(id: 4, login: 'alice') }
  let(:dismissed_at) { Time.zone.parse('2026-08-25 12:00:00') }
  let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let(:user_finder) { instance_double(Gitlab::GithubImport::UserFinder, user_id_for: approver.id) }

  subject(:service) { described_class.new(repository, client: client) }

  before do
    allow(Gitlab::GithubImport::UserFinder).to receive(:new).with(project, client).and_return(user_finder)
    allow(service).to receive(:push_reference)
  end

  def execute(merge_request: self.merge_request, author: self.author)
    service.execute(merge_request: merge_request, author: author, dismissed_at: dismissed_at)
  end

  def approve(user, merge_request: self.merge_request, created_at: dismissed_at - 1.hour)
    create(:approval, merge_request: merge_request, user: user, created_at: created_at)
    create(:system_note, project: project, noteable: merge_request, author: user,
      note: 'approved this merge request', system_note_metadata: build(:system_note_metadata, action: 'approved'))
  end

  describe '#execute' do
    context 'when the user approved the merge request' do
      before do
        approve(approver)
      end

      it 'removes the approval' do
        expect { execute }.to change { merge_request.approvals.count }.from(1).to(0)
      end

      it 'forgets the approval in memory too' do
        expect(merge_request.approved_by?(approver)).to be(true)

        execute

        expect(merge_request.approved_by?(approver)).to be(false)
      end

      it 'keeps the note that records the approval and adds an unapproval note, like GitLab does natively' do
        expect { execute }.to change { merge_request.notes.system.count }.from(1).to(2)

        unapproval = merge_request.notes.system.order(:id).last

        expect(unapproval).to have_attributes(
          note: 'unapproved this merge request', author_id: approver.id, created_at: dismissed_at,
          updated_at: dismissed_at
        )
        expect(unapproval.system_note_metadata.action).to eq('unapproved')
        expect(merge_request.notes.system.pluck(:note)).to include('approved this merge request')
      end

      it 'removes an approval created at the moment of the dismissal, as an imported one is' do
        merge_request.approvals.update_all(created_at: dismissed_at)

        expect { execute }.to change { merge_request.approvals.count }.from(1).to(0)
      end

      it 'keeps the approval, so a retry can still add the unapproval note, when the note cannot be created' do
        allow(Note).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

        expect { execute }.to raise_error(ActiveRecord::RecordInvalid)

        expect(merge_request.approvals.count).to eq(1)
        expect(merge_request.notes.system.pluck(:note)).to eq(['approved this merge request'])
      end

      it 'pushes a placeholder reference for the author of the unapproval note' do
        execute

        expect(service).to have_received(:push_reference)
          .with(project, merge_request.notes.system.order(:id).last, :author_id, author.id)
      end

      it 'keeps the approvals of other users' do
        approve(other_approver)

        expect { execute }.to change { merge_request.approvals.count }.from(2).to(1)

        expect(merge_request.approvals.pluck(:user_id)).to contain_exactly(other_approver.id)
      end

      it 'does nothing for a merged merge request, whose approvals are history' do
        merged = create(:merge_request, :merged, source_project: project, target_project: project)
        approve(approver, merge_request: merged)

        expect { execute(merge_request: merged) }.not_to change { [merged.approvals.count, merged.notes.count] }
      end

      it 'does nothing for a merge request that is being merged' do
        locked = create(:merge_request, :locked, source_project: project, target_project: project)
        approve(approver, merge_request: locked)

        expect { execute(merge_request: locked) }.not_to change { [locked.approvals.count, locked.notes.count] }
      end
    end

    context 'when the user approved the merge request after the review was dismissed' do
      before do
        approve(approver, created_at: dismissed_at + 1.minute)
      end

      it 'keeps the approval, which the dismissed review did not give' do
        expect { execute }.not_to change { merge_request.approvals.count }
      end

      it 'adds no unapproval note' do
        expect { execute }.not_to change { merge_request.notes.system.count }
      end
    end

    it 'does nothing when the user has no approval' do
      approve(other_approver)

      expect { execute }.not_to change { [merge_request.approvals.count, merge_request.notes.count] }
    end

    it 'does nothing for a review without an author' do
      approve(approver)

      expect { execute(author: nil) }.not_to change { [merge_request.approvals.count, merge_request.notes.count] }
    end
  end
end
