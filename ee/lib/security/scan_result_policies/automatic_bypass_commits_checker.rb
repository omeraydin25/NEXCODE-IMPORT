# frozen_string_literal: true

module Security
  module ScanResultPolicies
    # Checks that every commit of the latest merge request diff has a verified signature by the user.
    class AutomaticBypassCommitsChecker
      include ::Gitlab::Utils::StrongMemoize

      MAX_COMMITS = 1000

      def initialize(merge_request:, user:)
        @merge_request = merge_request
        @user = user
      end

      # @note Verified signatures cannot be spoofed, so this is what ties the commits to the user.
      # @return [Boolean]
      def signed_by_user?
        commits.present? && commit_not_signed_by_user.nil?
      end

      # @return [Commit, nil] the first commit without a verified signature by the user
      def commit_not_signed_by_user
        commits.find { |commit| verified_signer(commit) != user }
      end
      strong_memoize_attr :commit_not_signed_by_user

      private

      attr_reader :merge_request, :user

      def commits
        return [] if merge_request.merge_request_diff.commits_count.to_i > MAX_COMMITS

        merge_request.commits(load_from_gitaly: true).to_a
      end
      strong_memoize_attr :commits

      # @note Gitaly's signing key and SSH CA certificates belong to no user, so for those statuses
      #   the signer is the owner of the committer email, which the verification already checked.
      def verified_signer(commit)
        signature = commit.signature
        return unless signature&.verified_committer?

        signature.verified? ? signature.signed_by_user : commit.committer
      end
    end
  end
end
