# frozen_string_literal: true

module Security
  module SecurityOrchestrationPolicies
    module PolicyStore
      class UpdateService < BaseService
        # A change to any other attribute schedules a drift check. A rename regenerates
        # scope_rego without changing the scope, so scope_rego counts only when supplied.
        # scope_dimensions and violation_details are derived from policy_scope and rules, which already count.
        DRIFT_CHECK_IGNORED_ATTRIBUTES = %i[name description scope_rego scope_dimensions violation_details].freeze

        def initialize(container:, current_user:, policy_id:, params:)
          super(container: container, current_user: current_user, params: params)

          @policy_id = policy_id
        end

        def execute
          return forbidden_error unless authorized_to_write?(:update_govern_policy)
          return experiment_not_active_error unless experiment_active?
          return conflicting_scope_error if conflicting_scope?

          existing_policy = find_writable_policy(policy_id)
          return policy_not_found_error unless existing_policy

          # An update may omit trigger_type, so the stored trigger is checked too.
          trigger_types = [params[:trigger_type], existing_policy.trigger_type]
          return tool_call_trigger_disabled_error if trigger_types.any? { |type| tool_call_trigger_disabled?(type) }

          policy = ::Gitlab::PolicyStore.update(policy_id, params, readable_namespace_ids)
          if settings_drift_check_attributes_changed?(policy.changed_attribute_names)
            schedule_settings_drift_check(policy)
          end

          ServiceResponse.success(payload: { policy: policy })
        rescue ::Gitlab::PolicyStore::NotFound
          policy_not_found_error
        rescue ::Gitlab::PolicyStore::EngineError => error
          engine_error(error, policy_id: policy_id)
        rescue ::Gitlab::PolicyStore::ValidationError => error
          ServiceResponse.error(message: error.message, reason: :invalid)
        end

        private

        attr_reader :policy_id

        def settings_drift_check_attributes_changed?(changed)
          return true if (changed - DRIFT_CHECK_IGNORED_ATTRIBUTES).any?

          params.key?(:scope_rego) && changed.include?(:scope_rego)
        end
      end
    end
  end
end
