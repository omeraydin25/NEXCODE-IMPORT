# frozen_string_literal: true

module DependencyManagement
  module SecurityUpdate
    # Explains, once for each hold, why GitLab stopped updating a remediation merge request.
    module PausedRefreshNote
      class << self
        # @param reason [Symbol]
        # @return [String] stable across translations, so finding the note does not depend on the message text
        def marker(reason)
          "<!-- dependency_management_refresh_paused:#{reason} -->"
        end

        # @param merge_request [MergeRequest]
        # @param author [User] the service account that refreshes the merge request
        # @param reason [Symbol] :human_owned or :history_unchecked, from {BranchOwnership.hold_reason}
        # @return [void]
        # @note Only an explanation, so a failure is tracked and never undoes the skip.
        def post_once(merge_request:, author:, reason:)
          return if posted_for_current_hold?(merge_request, author, reason)

          note = ::Notes::CreateService.new(
            merge_request.project,
            author,
            noteable_type: merge_request.class.name,
            noteable_id: merge_request.id,
            note: "#{marker(reason)}\n\n#{message(reason)}"
          ).execute

          # A validation failure comes back as an unsaved note, not a raise.
          track(ActiveRecord::RecordInvalid.new(note), merge_request) unless note.persisted?
        rescue StandardError => e
          track(e, merge_request)
        end

        private

        # @param merge_request [MergeRequest]
        # @param author [User]
        # @param reason [Symbol]
        # @return [Boolean] true when this reason's newest note is newer than the service account's last version
        # @note Only a commit by the service account ends a hold here, so a hold released without one, as by a
        #   rebase, keeps its note. The reason can change inside a hold, so each reason gets one note.
        def posted_for_current_hold?(merge_request, author, reason)
          last_note = merge_request.notes.user.authored_by(author)
            .note_starting_with(marker(reason)).order_created_at_id_desc.first
          return false unless last_note

          last_version_at = BranchOwnership.last_bot_version_created_at(
            merge_request: merge_request, service_account: author
          )
          last_version_at.nil? || last_note.created_at > last_version_at
        end

        # @param reason [Symbol]
        # @return [String]
        # @note Closing is not offered as a way out, because a person's close records a dismissal.
        #   A revert adds commits, so it never releases a branch whose history GitLab cannot check.
        def message(reason)
          {
            history_unchecked: s_('DependencyManagement|GitLab stopped updating this merge request because it ' \
              'cannot check the branch history. GitLab tries again on its next run. If the branch has too many ' \
              'commits or no shared history with the target branch, merge it to end the pause. If the target ' \
              'branch no longer exists, change the target branch.'),
            human_owned: s_('DependencyManagement|GitLab stopped updating this merge request because it can no ' \
              'longer confirm that the branch holds only its own changes. To let GitLab update it again, merge ' \
              'it, or revert the commits GitLab did not write.')
          }.fetch(reason)
        end

        # @param error [Exception]
        # @param merge_request [MergeRequest]
        def track(error, merge_request)
          Gitlab::ErrorTracking.track_exception(error, merge_request_id: merge_request.id)
        end
      end
    end
  end
end
