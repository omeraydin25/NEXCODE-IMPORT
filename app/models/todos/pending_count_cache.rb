# frozen_string_literal: true

module Todos
  # The to-do badge count of a user in an isolated Organization only counts that Organization's to-dos,
  # so it lives under its own cache key: the legacy key with the Organization ID appended. This module
  # decides which key is read and written, and deletes both keys on invalidation. The Organization IDs it
  # takes are the users' home Organization IDs. `read_key` returns the key and the isolated Organization ID
  # to scope the count to, or nil when the count is not scoped.
  module PendingCountCache
    USERS_BATCH_SIZE = 1000
    DELETE_BATCH_SIZE = 1000

    class << self
      def key(user_id, organization_id = nil)
        ['users', user_id, 'todos_pending_count', organization_id].compact
      end

      # @note Uses the home Organization, not Current.organization, so Sidekiq writers produce the key requests read.
      def read_key(user)
        organization_id = if Feature.enabled?(:data_isolation, Feature.current_request)
                            isolated_organization_id(user.organization_id)
                          end

        [key(user.id, organization_id), organization_id]
      end

      # @note Deletes both keys regardless of the data_isolation flag, so a count cached while the flag was on
      #   can't come back after an invalidation with the flag off.
      def delete(user_id, organization_id)
        delete_for([[user_id, organization_id]])
      end

      # @note Deletes both keys of each user regardless of the data_isolation flag, as `delete` does.
      #   Sends one delete_multi per DELETE_BATCH_SIZE keys.
      def delete_for(pairs)
        cache_keys = pairs.flat_map do |user_id, organization_id|
          [key(user_id), (key(user_id, organization_id) if organization_id)]
        end

        delete_keys(cache_keys.compact)
        nil
      end

      # @note Looks up the home Organizations with `organization_ids_by_user_id`, then deletes as `delete_for`.
      #   A user the lookup misses still gets the legacy key deleted.
      def delete_for_user_ids(user_ids)
        organization_ids = organization_ids_by_user_id(user_ids)

        delete_for(user_ids.map { |id| [id, organization_ids[id]] })
        nil
      end

      # @note Deletes only the Organization keys, for writers that just wrote the legacy keys.
      #   Sends one delete_multi per DELETE_BATCH_SIZE keys.
      def delete_organization_keys_for(pairs)
        cache_keys = pairs.filter_map { |user_id, organization_id| key(user_id, organization_id) if organization_id }

        delete_keys(cache_keys)
        nil
      end

      def isolated_organization_ids_by_user_id(organization_ids)
        return {} if organization_ids.blank? || Feature.disabled?(:data_isolation, Feature.current_request)

        isolated_ids = isolated_organization_ids(organization_ids.values)

        organization_ids.select { |_user_id, organization_id| isolated_ids.include?(organization_id) }
      end

      def organization_ids_by_user_id(user_ids)
        user_ids.each_slice(USERS_BATCH_SIZE).each_with_object({}) do |ids, result|
          result.merge!(User.id_in(ids).limit(ids.size).pluck(:id, :organization_id).to_h)
        end
      end

      private

      # @note Callers check the data_isolation flag first.
      def isolated_organization_id(organization_id)
        return unless organization_id

        organization_id if organization_isolated?(organization_id)
      end

      def organization_isolated?(organization_id)
        tracker = ::Gitlab::Organizations::FallbackOrganizationTracker
        # rubocop:disable Gitlab/AvoidCurrentOrganization -- only read when assigned, like Gitlab::Organizations::Isolation
        current_organization = tracker.without_tracking { ::Current.organization if ::Current.organization_assigned }
        # rubocop:enable Gitlab/AvoidCurrentOrganization

        if current_organization&.id == organization_id
          return tracker.without_tracking do
            ::Gitlab::Database::DataIsolation::ScopeHelper.without_data_isolation { current_organization.isolated? }
          end
        end

        ::Gitlab::SafeRequestStore.fetch(isolation_request_store_key(organization_id)) do
          ::Gitlab::Database::DataIsolation::ScopeHelper.without_data_isolation do
            ::Organizations::OrganizationIsolation.where(organization_id: organization_id, isolated: true).exists?
          end
        end
      end

      def isolated_organization_ids(organization_ids)
        organization_ids = organization_ids.compact.uniq

        isolated_ids = ::Gitlab::Database::DataIsolation::ScopeHelper.without_data_isolation do
          ::Organizations::OrganizationIsolation.where(organization_id: organization_ids, isolated: true)
            .limit(organization_ids.size).pluck(:organization_id)
        end

        organization_ids.each do |id|
          ::Gitlab::SafeRequestStore.write(isolation_request_store_key(id), isolated_ids.include?(id))
        end

        isolated_ids
      end

      def isolation_request_store_key(organization_id)
        [:todos_pending_count_organization_isolated, organization_id]
      end

      # @note Sends one delete_multi per DELETE_BATCH_SIZE unique keys.
      def delete_keys(cache_keys)
        cache_keys.uniq.each_slice(DELETE_BATCH_SIZE) do |slice|
          Gitlab::Instrumentation::RedisClusterValidator.allow_cross_slot_commands do
            Rails.cache.delete_multi(slice)
          end
        end
        nil
      end
    end
  end
end
