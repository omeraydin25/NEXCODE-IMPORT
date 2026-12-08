# frozen_string_literal: true

module Resolvers
  module Workforce
    class HierarchiesResolver < BaseResolver
      type ::Types::Workforce::HierarchyType.connection_type, null: true

      def resolve
        ::Workforce::HierarchiesFinder.new(current_user, organization: ::Current.organization).execute
      end
    end
  end
end
