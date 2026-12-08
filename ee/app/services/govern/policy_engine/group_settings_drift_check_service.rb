# frozen_string_literal: true

module Govern
  module PolicyEngine
    class GroupSettingsDriftCheckService
      TRIGGER = ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_DRIFT_CHECKED
      IDS_PER_LOOKUP = ::Gitlab::PolicyStore::Ports::PolicyRepository::MAX_PER_PAGE

      def initialize(organization:, policy_ids:, govern_policy_id: nil)
        @organization = organization
        @policy_ids = policy_ids
        @govern_policy_id = govern_policy_id
      end

      # @return [ServiceResponse] with payload[:failed_policy_ids], the policies whose projects
      #   could not be listed because of a temporary error, payload[:last_error], the last such
      #   error, and payload[:attempted_count], the policies that were active and opted in
      def execute
        scheduler = SettingsDriftCheckScheduler.new(organization: organization, govern_policy_id: govern_policy_id)
        policy_ids.each_slice(IDS_PER_LOOKUP) { |ids| scheduler.schedule(active_policies(ids)) }
        scheduler.flush

        ServiceResponse.success(payload: {
          failed_policy_ids: scheduler.failed_policy_ids,
          attempted_count: scheduler.attempted_count,
          last_error: scheduler.last_error
        })
      end

      private

      attr_reader :organization, :policy_ids, :govern_policy_id

      def active_policies(ids)
        ::Gitlab::PolicyStore.list(
          organization_id: organization.id, trigger_type: TRIGGER,
          lifecycle_state: ::Gitlab::PolicyStore::Ports::PolicyRepository::DEFAULT_LIFECYCLE_STATE, ids: ids
        ).items
      end
    end
  end
end
