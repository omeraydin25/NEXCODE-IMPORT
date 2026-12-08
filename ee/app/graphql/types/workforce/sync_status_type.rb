# frozen_string_literal: true

module Types
  module Workforce
    class SyncStatusType < BaseObject # rubocop:disable Graphql/AuthorizeTypes -- authorized in the resolver
      graphql_name 'WorkforceSyncStatus'
      description 'Status of the workforce hierarchy sync of a group.'

      authorize_granular_token permissions: :read_workforce_sync, boundary: :group, boundary_type: :group

      field :status, Types::Workforce::LastSyncStatusEnum,
        null: false,
        method: :last_sync_status,
        description: 'Result of the latest sync.'

      field :last_successful_sync_at, ::Types::TimeType,
        null: true,
        description: 'Timestamp of the latest successful sync.'

      field :matched_count, GraphQL::Types::Int,
        null: true,
        description: 'Number of people in the hierarchy who are matched to a GitLab user.'

      field :unmatched_count, GraphQL::Types::Int,
        null: true,
        description: 'Number of people in the hierarchy who are not matched to a GitLab user.'

      def matched_count
        with_people_counts { |counts| counts[:matched] }
      end

      def unmatched_count
        with_people_counts { |counts| counts[:unmatched] }
      end

      private

      def with_people_counts(&block)
        hierarchy = object.hierarchy
        return yield(::Workforce::Sync::Status::NO_PEOPLE) unless hierarchy

        counts = BatchLoader::GraphQL.for(hierarchy.id).batch do |hierarchy_ids, loader|
          ::Workforce::Sync::Status.people_counts(hierarchy_ids).each { |id, value| loader.call(id, value) }
        end

        ::Gitlab::Graphql::Lazy.with_value(counts, &block)
      end
    end
  end
end
