# frozen_string_literal: true

module Users
  class UpdateTodoCountCacheService < BaseService
    QUERY_BATCH_SIZE = 10

    attr_reader :users

    # @note Takes Users or User IDs. Users skip the query for their home Organization IDs.
    def initialize(users)
      @users = users
    end

    def execute
      records, ids = users.partition { |user| user.is_a?(User) }
      user_ids = users.map { |user| user.is_a?(User) ? user.id : user }
      organization_ids = records.to_h { |user| [user.id, user.organization_id] }
        .merge(Todos::PendingCountCache.organization_ids_by_user_id(ids))
      isolated_organization_ids = Todos::PendingCountCache.isolated_organization_ids_by_user_id(organization_ids)

      user_ids.each_slice(QUERY_BATCH_SIZE) do |user_ids_batch|
        todo_counts = Todo.for_user(user_ids_batch).pending_count_by_user_id

        user_ids_batch.each do |user_id|
          write_count(Todos::PendingCountCache.key(user_id), todo_counts.fetch(user_id, 0))
        end

        update_isolated_counts(isolated_organization_ids.slice(*user_ids_batch))
      end

      # A count cached while the data_isolation flag was on would otherwise outlive writes with it off.
      Todos::PendingCountCache.delete_organization_keys_for(organization_ids.except(*isolated_organization_ids.keys))
      nil
    end

    private

    # @note Isolated users read a count filtered to their Organization, so they get it under its own key.
    def update_isolated_counts(isolated_organization_ids)
      isolated_organization_ids
        .group_by { |_user_id, organization_id| organization_id }
        .each do |organization_id, users|
          ids = users.map(&:first)
          todo_counts = Todo.for_user(ids).for_organization(organization_id).pending_count_by_user_id

          ids.each do |user_id|
            write_count(Todos::PendingCountCache.key(user_id, organization_id), todo_counts.fetch(user_id, 0))
          end
        end

      nil
    end

    def write_count(cache_key, count)
      Rails.cache.write(cache_key, count, expires_in: User::COUNT_CACHE_VALIDITY_PERIOD)
    end
  end
end
