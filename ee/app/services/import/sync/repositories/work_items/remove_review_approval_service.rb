# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # Removes the approval of a dismissed GitHub review, as MergeRequests::RemoveApprovalService does natively.
        # The approval note stays, an unapproval note is added, and merged or locked merge requests are left alone.
        # An approval made after the dismissal is kept: a dismissed review with no note is applied on every pass.
        class RemoveReviewApprovalService
          include ::Import::PlaceholderReferences::Pusher

          UNAPPROVAL_NOTE = 'unapproved this merge request'

          def initialize(repository, client:)
            @project = repository.project
            @client = client
          end

          def execute(merge_request:, author:, dismissed_at:)
            return unless author
            return if merge_request.merged? || merge_request.locked?

            user_id = ::Gitlab::GithubImport::UserFinder.new(project, client).user_id_for(author)
            approval = merge_request.approvals.find_by(user_id: user_id) # rubocop:disable CodeReuse/ActiveRecord -- single lookup of this user's approval
            return unless approval
            return if approval.created_at > dismissed_at

            # One transaction: if the note failed after the approval was gone, a retry would find no approval
            # and never add the note.
            note = ::ApplicationRecord.transaction do
              approval.destroy!
              create_unapproval_note(merge_request, user_id, dismissed_at)
            end

            merge_request.reset_approval_cache!
            push_reference(project, note, :author_id, author.id)
          end

          private

          attr_reader :project, :client

          def create_unapproval_note(merge_request, user_id, dismissed_at)
            ::Note.create!(
              importing: true,
              noteable_id: merge_request.id,
              noteable_type: 'MergeRequest',
              project_id: project.id,
              author_id: user_id,
              note: UNAPPROVAL_NOTE,
              system: true,
              system_note_metadata: ::SystemNoteMetadata.new(action: 'unapproved'),
              created_at: dismissed_at,
              updated_at: dismissed_at
            )
          end
        end
      end
    end
  end
end
