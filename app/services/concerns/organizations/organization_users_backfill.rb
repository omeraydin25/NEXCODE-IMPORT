# frozen_string_literal: true

module Organizations
  # Upserts the members of groups and projects as users of an Organization, in batches.
  # Including classes define #organization, and can set their own BATCH_SIZE.
  module OrganizationUsersBackfill
    BATCH_SIZE = 1000

    private

    # rubocop:disable CodeReuse/ActiveRecord -- batched backfill queries not suitable for model scopes
    # @return [Array<Integer>] the ids of the human users who own every one of the groups, now owners of the
    #   Organization
    # @note The result is bounded: it is the intersection of the groups' owners. Bots and service accounts join as
    #   default users through the member backfill, so a token with the Owner role gains no Organization owner powers.
    def upsert_organization_owners_of(top_level_group_ids)
      # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- result bounded by HAVING intersection
      owner_user_ids = GroupMember.with_source_id(top_level_group_ids).non_invite.non_request
        .all_owners
        .group(:user_id)
        .having('COUNT(DISTINCT source_id) = ?', top_level_group_ids.size)
        .pluck(:user_id)
      owner_user_ids = User.id_in(owner_user_ids).human.pluck(:id) if owner_user_ids.any?
      # rubocop:enable Database/AvoidUsingPluckWithoutLimit

      upsert_organization_users(owner_user_ids, :owner)
      owner_user_ids
    end

    def backfill_members_for(sources, member_class)
      sources.each_batch(of: self.class::BATCH_SIZE) do |source_batch|
        source_batch.pluck(:id).each do |source_id| # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- bounded by each_batch
          member_class.with_source_id(source_id).non_invite.non_request
            .each_batch(of: self.class::BATCH_SIZE) do |member_batch|
              # uniq collapses a user's multiple in-batch memberships; cross-batch dupes fall to :skip.
              user_ids = member_batch.pluck(:user_id).compact.uniq # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- bounded by each_batch
              upsert_organization_users(user_ids, :default)
            end
        end
      end
    end
    # rubocop:enable CodeReuse/ActiveRecord

    # @note An existing row keeps its access level, except that :owner promotes it.
    def upsert_organization_users(user_ids, access_level)
      return if user_ids.empty?

      records = user_ids.map do |user_id|
        { organization_id: organization.id, user_id: user_id, access_level: access_level }
      end

      on_duplicate = if access_level == :owner
                       Arel.sql('access_level = EXCLUDED.access_level')
                     else
                       :skip
                     end

      ::Organizations::OrganizationUser.upsert_all(
        records,
        unique_by: [:organization_id, :user_id],
        on_duplicate: on_duplicate
      )
      ::Organizations::OrganizationUser.forget_owner_user_ids(organization.id) if access_level == :owner
    end
  end
end
