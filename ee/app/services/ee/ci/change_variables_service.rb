# frozen_string_literal: true

module EE
  module Ci
    module ChangeVariablesService
      extend ::Gitlab::Utils::Override

      override :execute
      def execute
        super.tap do |result|
          log_audit_events if result
        end
      end

      private

      def log_audit_events
        params[:variables_attributes].each do |variable_params|
          action = variable_action(variable_params)
          target = target_variable(action, variable_params)

          ::Ci::AuditVariableChangeService.new(
            container: container,
            current_user: current_user,
            params: { action: action, variable: target }
          ).execute
        end
      end

      def find_variable_by_id(target_id)
        container.variables.find { |variable| variable.id.to_s == target_id.to_s }
      end

      # @note The same key can exist once per environment scope, so match on
      #   both. Matching on the key alone can return another variable and
      #   record its attributes in the audit event. The models strip
      #   whitespace from both attributes when saving, so strip the params too.
      def find_created_variable(variable_params)
        key = variable_params[:key].to_s.strip
        environment_scope = variable_params[:environment_scope].to_s.strip.presence

        container.variables.find do |variable|
          variable.key == key &&
            variable.environment_scope == (environment_scope || default_environment_scope(variable))
        end
      end

      # @note Read from the matched variable rather than `variable_class`, so a
      #   container without an association reflection (as in the CE spec) works.
      def default_environment_scope(variable)
        variable.class.column_defaults['environment_scope']
      end

      def variable_class
        container.class.reflect_on_association(:variables).klass
      end

      def variable_action(variable_params)
        if variable_params[:_destroy]
          :destroy
        elsif variable_params[:id].nil?
          :create
        else
          :update
        end
      end

      def target_variable(action, variable_params)
        case action
        when :create
          find_created_variable(variable_params)
        when :update
          find_variable_by_id(variable_params[:id])
        when :destroy
          variable_class.new(variable_params.except(:_destroy))
        end
      end
    end
  end
end
