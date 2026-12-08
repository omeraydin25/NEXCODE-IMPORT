# frozen_string_literal: true

module Ai
  module Catalog
    # Removes service account project memberships, keeping those an item consumer still needs.
    class ServiceAccountProjectMemberRemoveService
      MemberDeletionError = Class.new(StandardError)

      BATCH_SIZE = 1000
      # Each deleted authorization reads and writes pages no earlier batch touched, so a cold
      # 1,000-row delete runs for seconds. Smaller statements keep each one short.
      REVOKE_BATCH_SIZE = 100

      # @param memberships [ActiveRecord::Relation<ProjectMember>] service account project memberships
      # @param current_user [User, nil] passed to Members::DestroyService; nil records a system removal
      # @param destroy_options [Hash] extra Members::DestroyService options
      def initialize(memberships, current_user:, **destroy_options)
        @memberships = memberships
        @current_user = current_user
        @destroy_options = destroy_options
        @bulk_revoke_by_user_id = {}
      end

      def execute
        # One query per batch: the hierarchy worker's memberships resolve every project in the hierarchy, and
        # each_batch would run that twice per batch.
        memberships.preload(:user).find_in_batches(batch_size: BATCH_SIZE) { |batch| remove_batch(batch) } # rubocop:disable CodeReuse/ActiveRecord -- avoids loading the user once per membership

        ServiceResponse.success
      end

      private

      attr_reader :memberships, :current_user, :destroy_options

      def remove_batch(members)
        members.each { |member| remove(member) }
      ensure
        revoke_project_authorizations(members.select(&:destroyed?))
      end

      def remove(member)
        return if ItemConsumer.service_account_needed_for_project?(member.user_id, member.source_id)

        ::Members::DestroyService.new(
          member,
          current_user: current_user,
          skip_authorized_projects_refresh: bulk_revoke?(member.user),
          **destroy_options
        ).execute

        return if member.destroyed?

        error = "Could not delete member: #{member.errors.full_messages.to_sentence}"

        ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
          MemberDeletionError.new(error), { project_id: member.source_id, service_account_id: member.user_id }
        )
      end

      # @note Only when the user has no group memberships, so their access to these projects comes from the
      #   project memberships alone and deleting the authorizations can't remove access a group grants.
      def bulk_revoke?(user)
        @bulk_revoke_by_user_id.fetch(user.id) do
          @bulk_revoke_by_user_id[user.id] = !user.group_members.exists?
        end
      end

      # @note Writes after commit under the user's lock, like the other synchronous refreshes. The members delete
      #   trigger queued the same refresh, so a lock timeout is logged rather than failing the removal.
      def revoke_project_authorizations(members)
        members_by_user_id = members.select { |member| bulk_revoke?(member.user) }.group_by(&:user_id)

        ActiveRecord.after_all_transactions_commit do
          members_by_user_id.each do |user_id, user_members|
            user_members.map(&:source_id).each_slice(REVOKE_BATCH_SIZE) do |project_ids|
              revoke_logging_lock_timeout(user_id, project_ids)
            end
          end
        end
      end

      def revoke_logging_lock_timeout(user_id, project_ids)
        ::Authz::ProjectAuthorizations::WriteBatchService.new(user_id: user_id).execute(project_ids) do |ids|
          ::ApplicationRecord.uncached do
            ::Authz::UserProjectGrants.new(user_id, cached: false).max_access_levels(ids)
          end
        end
      rescue ActiveRecord::LockWaitTimeout => e
        Gitlab::AppJsonLogger.warn(
          event: 'project_authorizations_refresh_lock_timeout',
          Labkit::Fields::GL_USER_ID.to_sym => user_id,
          'project_refresh.service': self.class.name,
          Labkit::Fields::ERROR_MESSAGE.to_sym => e.message
        )
      end
    end
  end
end
