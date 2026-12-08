# frozen_string_literal: true

# rubocop:disable Gitlab/BoundedContexts -- the TimeTracking module already exists and holds the other timelog category code as well
module TimeTracking
  module TimelogCategories
    class BaseService < ::BaseContainerService
      def initialize(namespace:, current_user:, params: {})
        @namespace = namespace
        super(container: namespace, current_user: current_user, params: params)
      end

      private

      def error(message)
        ServiceResponse.error(message: Array(message))
      end
    end
  end
end
# rubocop:enable Gitlab/BoundedContexts
