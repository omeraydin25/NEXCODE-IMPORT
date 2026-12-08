# frozen_string_literal: true

module Organizations
  module Transfer
    class OrganizationUsersService
      include BaseServiceUtility
      include Gitlab::Utils::StrongMemoize
      include Organizations::OrganizationUsersBackfill

      BATCH_SIZE = 1000

      def initialize(organization:)
        @organization = organization
      end

      def execute
        return ServiceResponse.error(message: 'Organization is required') unless organization
        return ServiceResponse.success if top_level_group_ids.empty?

        # Owner derivation ("owns every TLG") is a one-time bootstrap: re-running it on an
        # active organization could wrongly re-grant ownership.
        upsert_organization_owners unless organization.active?
        upsert_all_users_as_default

        ServiceResponse.success
      end

      private

      attr_reader :organization

      # @note Users who are owners of all top-level groups become organization owners.
      def upsert_organization_owners
        upsert_organization_owners_of(top_level_group_ids)
      end

      def upsert_all_users_as_default
        backfill_members_for(organization.groups, GroupMember)
        backfill_members_for(organization.projects, ProjectMember)
      end

      # rubocop:disable CodeReuse/ActiveRecord -- complex queries not suitable for model scopes
      def top_level_group_ids
        organization.groups.top_level.pluck(:id) # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- bounded by org TLG count
      end
      # rubocop:enable CodeReuse/ActiveRecord
      strong_memoize_attr :top_level_group_ids
    end
  end
end
