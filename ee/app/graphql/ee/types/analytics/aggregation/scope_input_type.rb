# frozen_string_literal: true

module EE
  module Types
    module Analytics
      module Aggregation
        module ScopeInputType
          extend ActiveSupport::Concern

          prepended do
            argument :workforce_unit_ids, [::Types::GlobalIDType[::Workforce::Unit]],
              required: false,
              validates: { length: { maximum: ::Types::BaseArgument::MAX_ARRAY_SIZE } },
              experiment: { milestone: '19.7' },
              description: 'Workforce units to aggregate data for ' \
                "(maximum is #{::Types::BaseArgument::MAX_ARRAY_SIZE}). Narrows the data to the members of the " \
                "units and of their descendant units, at most #{::Workforce::ResolveUnitUsersService::MAX_USERS} " \
                "users. Applies on top of `groupFullPaths` and `projectFullPaths`. " \
                'Units are not accessible unless the workforce unit ' \
                'filter is enabled for the user or the tenant. A granular personal access token also needs ' \
                'the `read_workforce_hierarchy` permission on the tenant group of every unit.'
          end
        end
      end
    end
  end
end
