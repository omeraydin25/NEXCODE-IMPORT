# frozen_string_literal: true

module Groups
  module Observability
    class SetupController < BaseController
      include ::Observability::SetupActions

      private

      def observability_namespace
        group
      end

      def observability_export_variable
        ::Observability::GroupO11ySetting.nearest_export_variable_for(group)
      end

      def observability_context_label
        'group'
      end
    end
  end
end
