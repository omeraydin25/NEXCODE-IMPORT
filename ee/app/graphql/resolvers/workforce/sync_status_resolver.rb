# frozen_string_literal: true

module Resolvers
  module Workforce
    class SyncStatusResolver < BaseResolver
      type Types::Workforce::SyncStatusType, null: true

      alias_method :group, :object

      # @note Authorized in the batch, so that the access levels and plans of all the groups are preloaded.
      def resolve
        BatchLoader::GraphQL.for(group).batch(key: current_user) do |groups, loader, args|
          user = args[:key]
          ::Preloaders::GroupPolicyPreloader.new(groups, user).execute
          readable_groups = groups.select { |group| Ability.allowed?(user, :read_workforce_sync, group) }

          ::Workforce::Sync::Status.for_groups(readable_groups).each_value do |status|
            loader.call(status.group, status)
          end
        end
      end
    end
  end
end
