# frozen_string_literal: true

module Resolvers
  module WorkItems
    module Statuses
      class StatusResolver < Resolvers::WorkItems::BaseResolver
        type Types::WorkItems::StatusType, null: true

        def resolve
          work_item.status_with_fallback
        end

        private

        def work_item
          @work_item ||= object.is_a?(Issue) ? object : object.work_item
        end
      end
    end
  end
end
