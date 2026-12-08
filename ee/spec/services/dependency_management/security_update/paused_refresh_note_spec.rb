# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::PausedRefreshNote, feature_category: :dependency_management do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:author) { create(:user, :service_account, developer_of: project) }
  let_it_be(:person) { create(:user, developer_of: project) }
  let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project) }

  describe '.post_once' do
    let(:reason) { :human_owned }

    def post_once
      described_class.post_once(merge_request: merge_request, author: author, reason: reason)
    end

    def paused_notes
      merge_request.notes.authored_by(author)
        .select { |note| note.note.include?('dependency_management_refresh_paused') }
    end

    it 'explains why updates stopped and names merge and revert as the ways out', :aggregate_failures do
      expect { post_once }.to change { merge_request.notes.authored_by(author).count }.by(1)

      body = paused_notes.first.note
      expect(body).to include(s_(
        'DependencyManagement|GitLab stopped updating this merge request because it can no longer ' \
          'confirm that the branch holds only its own changes. To let GitLab update it again, merge it, ' \
          'or revert the commits GitLab did not write.'
      ))
      # A person's close records a dismissal, so closing is never offered as a way out.
      expect(body).not_to match(/clos/i)
    end

    context 'when GitLab cannot check the branch history' do
      let(:reason) { :history_unchecked }

      it 'says GitLab tries again, and names merge or a new target as the ways out', :aggregate_failures do
        post_once

        body = paused_notes.first.note
        expect(body).to include(s_(
          'DependencyManagement|GitLab stopped updating this merge request because it cannot check the ' \
            'branch history. GitLab tries again on its next run. If the branch has too many commits or no ' \
            'shared history with the target branch, merge it to end the pause. If the target branch no ' \
            'longer exists, change the target branch.'
        ))
        expect(body).not_to match(/revert|clos/i)
      end
    end

    it 'posts the note only once' do
      2.times { post_once }

      expect(paused_notes.size).to eq(1)
    end

    it 'does not count a comment by someone else' do
      create(:note, noteable: merge_request, project: project, note: "#{described_class.marker(reason)}\n\nx")

      expect { post_once }.to change { paused_notes.size }.from(0).to(1)
    end

    it 'does not count another comment by the service account' do
      create(:note, noteable: merge_request, project: project, author: author, note: 'unrelated')

      expect { post_once }.to change { paused_notes.size }.from(0).to(1)
    end

    context 'when the branch gets new commits after the note' do
      let!(:original_head) { project.repository.commit(merge_request.source_branch).sha }

      after do
        head = project.repository.commit(merge_request.source_branch).sha
        unless head == original_head
          project.repository.update_branch(merge_request.source_branch, user: author, newrev: original_head,
            oldrev: head)
        end
      end

      # @param user [User]
      # @note A fresh record, because a loaded merge request memoizes its source branch head.
      def push_and_record_version(user)
        project.repository.create_file(user, "#{user.username}.md", 'x', message: 'edit',
          branch_name: merge_request.source_branch)
        MergeRequest.find(merge_request.id).reload_diff(user)
      end

      it 'posts again for a hold that follows a refresh by the service account' do
        post_once
        travel_to(1.minute.from_now) { push_and_record_version(author) }

        travel_to(2.minutes.from_now) do
          expect { post_once }.to change { paused_notes.size }.from(1).to(2)
        end
      end

      it 'does not post again after a push by a person during the hold' do
        push_and_record_version(author)
        travel_to(1.minute.from_now) { post_once }
        travel_to(2.minutes.from_now) { push_and_record_version(person) }

        travel_to(3.minutes.from_now) do
          expect { post_once }.not_to change { paused_notes.size }
        end
      end

      it 'posts once more when the reason changes during the hold', :aggregate_failures do
        described_class.post_once(merge_request: merge_request, author: author, reason: :history_unchecked)
        travel_to(1.minute.from_now) { push_and_record_version(person) }

        travel_to(2.minutes.from_now) do
          expect { 2.times { post_once } }.to change { paused_notes.size }.from(1).to(2)
        end
        expect(paused_notes.last.note).to start_with(described_class.marker(:human_owned))
      end
    end

    it 'tracks a reason that is not a hold, and posts nothing', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(KeyError), merge_request_id: merge_request.id)

      expect { described_class.post_once(merge_request: merge_request, author: author, reason: :unknown) }
        .not_to change { merge_request.notes.count }
    end

    it 'tracks a failure instead of raising' do
      allow(::Notes::CreateService).to receive(:new).and_raise(StandardError, 'boom')

      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(StandardError), merge_request_id: merge_request.id)
      expect { post_once }.not_to raise_error
    end

    it 'tracks a note the service could not save' do
      unsaved = build(:note, noteable: merge_request, project: project, author: author)
      unsaved.errors.add(:base, 'Maximum number of comments exceeded')
      allow_next_instance_of(::Notes::CreateService) do |service|
        allow(service).to receive(:execute).and_return(unsaved)
      end

      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(ActiveRecord::RecordInvalid), merge_request_id: merge_request.id)

      post_once
    end
  end
end
