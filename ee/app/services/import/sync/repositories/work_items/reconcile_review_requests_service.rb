# frozen_string_literal: true

module Import
  module Sync
    module Repositories
      module WorkItems
        # Applies the reviewers requested on a GitHub pull request to its merge request.
        # GitHub drops a user from the requested reviewers once they review, so a reviewer is only removed
        # while still unreviewed, after the review states of the pull request have been applied.
        class ReconcileReviewRequestsService
          REVIEW_STATES = {
            'APPROVED' => :approved,
            'CHANGES_REQUESTED' => :requested_changes,
            'COMMENTED' => :reviewed,
            'DISMISSED' => :unapproved
          }.freeze
          DECISIONS = %i[approved requested_changes].freeze

          def initialize(repository, client:, verify_fence:)
            @project = repository.project
            @client = client
            @verify_fence = verify_fence
            @user_finder = ::Gitlab::GithubImport::UserFinder.new(project, client)
          end

          # @param merge_request [MergeRequest] the merge request imported from the pull request
          # @param requested_reviewers [Array<Hash>, nil] the pull request's `requested_reviewers`; nil when missing
          # @param reviews [Array<Hash>] the pull request's reviews, oldest first
          # @return [void]
          def execute(merge_request, requested_reviewers:, reviews:)
            # A missing list must not be read as nobody being requested, which would remove every reviewer.
            return if requested_reviewers.nil?

            verify_fence.call

            requested = map_users(requested_reviewers)
            requested_user_ids = requested.map(&:last)
            reviewed_user_ids = sync_review_states(merge_request, reviews, requested_user_ids)
            add_requested_reviewers(merge_request, requested)
            removed_user_ids = remove_unrequested_reviewers(merge_request, requested_user_ids)

            invalidate_cache_counts(requested_user_ids + reviewed_user_ids + removed_user_ids)

            nil
          end

          private

          attr_reader :project, :client, :verify_fence, :user_finder

          # @param provider_users [Array<Hash>] GitHub users
          # @return [Array<Array>] [provider_user, user_id] pairs, without users that map to no GitLab user
          def map_users(provider_users)
            provider_users.filter_map do |provider_user|
              user_id = user_id_for(provider_user)
              [provider_user, user_id] if user_id
            end
          end

          def user_id_for(provider_user)
            return unless provider_user

            user_finder.user_id_for(::Gitlab::GithubImport::Representation::User.from_api_response(provider_user),
              ghost: false)
          end

          # @note GitHub is the source of truth, so the latest review overwrites the state of an existing reviewer.
          #   A requested user has not reviewed since the request, whatever older reviews they left.
          #   Reviewers already in the target state are skipped, so updated_at only moves on a state change.
          def sync_review_states(merge_request, reviews, requested_user_ids)
            states_by_user_id = latest_review_states(reviews).except(*requested_user_ids)

            states_by_user_id.group_by { |_user_id, state| state }.each do |state, user_states|
              merge_request.merge_request_reviewers_with(user_states.map(&:first)).not_in_state(state)
                .update_all_state(state)
            end

            states_by_user_id.keys
          end

          # @note A comment keeps an approval or requested changes, as it does on GitHub and in GitLab.
          def latest_review_states(reviews)
            reviews.each_with_object({}) do |review, states|
              state = REVIEW_STATES[review[:state]]
              next unless state

              user_id = user_id_for(review[:user])
              next unless user_id
              next if review[:state] == 'COMMENTED' && DECISIONS.include?(states[user_id])

              states[user_id] = state
            end
          end

          # @note Skips existing reviewers, because the importer would run a failing INSERT for each of them.
          def add_requested_reviewers(merge_request, requested)
            existing_user_ids = merge_request.merge_request_reviewers_with(requested.map(&:last)).map(&:user_id)
            new_reviewers = requested.reject { |_provider_user, user_id| existing_user_ids.include?(user_id) }
            return if new_reviewers.empty?

            representation = ::Gitlab::GithubImport::Representation::PullRequests::ReviewRequests.from_api_response({
              merge_request_id: merge_request.id,
              merge_request_iid: merge_request.iid,
              users: new_reviewers.map(&:first)
            })

            ::Gitlab::GithubImport::Importer::PullRequests::ReviewRequestImporter
              .new(representation, project, client).execute
          end

          def remove_unrequested_reviewers(merge_request, requested_user_ids)
            unrequested = merge_request.merge_request_reviewers.unreviewed.not_for_users(requested_user_ids).to_a
            return [] if unrequested.empty?

            merge_request.merge_request_reviewers.unreviewed.id_in(unrequested.map(&:id)).delete_all

            unrequested.map(&:user_id)
          end

          def invalidate_cache_counts(user_ids)
            ::User.id_in(user_ids.uniq).each(&:invalidate_merge_request_cache_counts)
          end
        end
      end
    end
  end
end
