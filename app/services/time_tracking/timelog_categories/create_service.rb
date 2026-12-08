# frozen_string_literal: true

# rubocop:disable Gitlab/BoundedContexts -- the TimeTracking module already exists and holds the other timelog category code as well
module TimeTracking
  module TimelogCategories
    class CreateService < BaseService
      def execute
        return error_no_permissions unless allowed?

        timelog_category = @namespace.timelog_categories.create(params)

        return error_creating(timelog_category) unless timelog_category.persisted?

        ServiceResponse.success(payload: { timelog_category: timelog_category })
      end

      private

      def allowed?
        can?(current_user, :create_timelog_category, @namespace)
      end

      def error_no_permissions
        error('You have insufficient permissions to create timelog categories for this namespace')
      end

      def error_creating(timelog_category)
        error(timelog_category.errors.full_messages)
      end
    end
  end
end
# rubocop:enable Gitlab/BoundedContexts
