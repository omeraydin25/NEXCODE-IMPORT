# frozen_string_literal: true

module Projects
  module Observability
    class SetupController < BaseController
      include ::Observability::SetupActions

      private

      # @note Once enabled, portal readers can view setup details; enabling stays Owner-only.
      def required_ability
        observability_setting ? :read_observability_portal : super
      end

      def observability_namespace
        project.namespace
      end

      def observability_setting
        ::Observability::GroupO11ySetting.observability_setting_for(observability_namespace)
      end
      strong_memoize_attr :observability_setting

      def observability_export_variable
        observability_setting.observability_export_variable_for(project)
      end

      def observability_context_label
        'project'
      end
    end
  end
end
