# frozen_string_literal: true

module EE
  module WorkItems
    module CreateService
      extend ::Gitlab::Utils::Override
      include ::WorkItems::SyncAsEpic

      override :execute
      def execute(skip_system_notes: false)
        if params_include_state_and_status_changes?
          return error(::WorkItems::WidgetableService::STATE_AND_STATUS_CHANGES_ERROR, :bad_request)
        end

        super
      end

      private

      attr_reader :widget_params, :callbacks

      override :run_after_create_callbacks
      def run_after_create_callbacks(work_item)
        create_epic_for!(work_item) if work_item.group_epic_work_item?
        super
      end

      override :initialize_callbacks!
      def initialize_callbacks!(work_item)
        super

        return if callbacks.any?(::WorkItems::Callbacks::Status)

        base_type = work_item.work_item_type.base_type
        root_namespace = work_item.resource_parent.root_ancestor
        return unless ::WorkItems::Statuses::Availability.write_rows_without_license?(base_type, root_namespace)

        callbacks << ::WorkItems::Callbacks::Status.new(issuable: work_item, current_user: current_user, params: {})
      end
    end
  end
end
