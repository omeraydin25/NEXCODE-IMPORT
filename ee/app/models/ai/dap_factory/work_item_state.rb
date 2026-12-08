# frozen_string_literal: true

module Ai
  module DapFactory
    # The Software Factory state of one work item, and the checks of a send. The state reads the active work item
    # automations of the project. The send checks, and so `sendable_by?`, also read `.gitlab-dap-factory.yml`.
    class WorkItemState
      include ::Gitlab::Utils::StrongMemoize

      REQUIRED_WIDGETS = %i[agent_plan status].freeze

      # @param work_item [WorkItem]
      def initialize(work_item)
        @work_item = work_item
      end

      # @return [Boolean] true for a project work item with the Workplan and status widgets, in a project
      #   where the Software Factory is available
      def available?
        project.present? && supported_type? && ::Gitlab::Ai::SoftwareFactory.available?(project)
      end
      strong_memoize_attr :available?

      # @param user [User, nil]
      # @return [Boolean] true when an active automation has the `software_factory_enabled` rule, and a send by
      #   the user passes all checks of `send_refusal`
      # @note Every status automation of a Sync setup, and the build automation of a `/setup-factory` setup, has the
      #   `software_factory_enabled` rule, so the rule tells a project with a factory setup from a project with only
      #   other automations.
      def sendable_by?(user)
        available? && software_factory_automation? && send_refusal(user).nil?
      end

      # @param user [User, nil]
      # @return [ServiceResponse, nil] the error that refuses a send by the user, or nil when the send can start
      # @note AI planning cannot be turned off, so a send runs these checks before its first write. The checks
      #   that read the file run last.
      def send_refusal(user)
        return error(s_('DapSoftwareFactory|You cannot send this work item.'), :forbidden) unless allowed?(user)
        return error(not_available_message, :not_available) unless available?
        return error(closed_message, :closed) unless work_item.open?
        return error(in_factory_message, :in_factory) if in_factory?
        return error(flow_without_chaining_message, :flow_without_chaining) if flow_without_chaining?(user)
        return error(invalid_file_message, :invalid_file) if file_validation && !file_validation.valid?
        return error(not_set_up_message, :not_set_up) if triage_status.blank?
        return error(invalid_status_message, :invalid_status) unless open_status_of_type?(triage_status)
        return error(status_unchanged_message, :status_unchanged) if current_status_name == triage_status

        error(no_automation_message, :no_automation) unless starts_automation_on?(triage_status)
      end

      # @return [Boolean] true for an open work item with AI planning on, when an active automation starts on
      #   its current status, or an active automation for a status ran on it
      # @note A Workplan from the widget also turns on AI planning, so AI planning alone does not mean that
      #   the work item is in the factory. A stage that a person or an on-finish setting enters, such as
      #   review, starts no automation, so the earlier runs count. A closed work item leaves the factory.
      def in_factory?
        return false unless work_item.open? && work_item.ai_planning_enabled?

        starts_automation_on?(current_status_name) || status_automation_ran?
      end
      strong_memoize_attr :in_factory?

      # @param status_name [String, nil]
      # @return [Boolean] true when an active automation starts if the work item, with AI planning on,
      #   moves to the status
      # @note The automations that `/setup-factory` writes hold the IDs of the `work_item_types` list of the file,
      #   so for them this check also refuses a work item type that the factory does not start on.
      def starts_automation_on?(status_name)
        return false if status_name.blank?

        data = {
          'action' => 'status_changed',
          'status' => { 'name' => status_name },
          'work_item_type_id' => work_item.work_item_type_id,
          'software_factory_enabled' => true
        }

        filtered_automations.any? do |trigger|
          ::Ai::FlowTriggers::FilterEvaluator.new(flow_trigger: trigger, hook_scope: :work_item, data: data).allowed?
        end
      end

      # @return [String, nil] the triage status of `.gitlab-dap-factory.yml` on the default branch
      # @note The validator gives the status name as the project spells it.
      def triage_status
        stage = file_validation&.configuration&.stage(:triage)
        stage.status unless stage.nil? || stage.skipped?
      end
      strong_memoize_attr :triage_status

      private

      attr_reader :work_item

      def project
        work_item.project
      end

      # @return [Gitlab::Ai::DapFactory::Validator::Result, nil] nil when the default branch has no file
      # @note The result has no configuration when the file has an error, also in a stage other than triage.
      def file_validation
        ::Ai::DapFactory::ConfigurationFile.new(project).sync_validation
      end
      strong_memoize_attr :file_validation

      def supported_type?
        REQUIRED_WIDGETS.all? { |widget| work_item.get_widget(widget) }
      end

      def allowed?(user)
        Ability.allowed?(user, :update_work_item, work_item) &&
          Ability.allowed?(user, :set_work_item_metadata, work_item)
      end

      # @param user [User, nil]
      # @return [Boolean]
      # @note A status change by a flow starts automations only through bounded chaining, as the trigger worker
      #   checks. Without it, the send turns on AI planning and starts nothing.
      def flow_without_chaining?(user)
        return false unless ::Gitlab::Auth::Identity.currently_linked&.link_context == :authentication

        !Feature.enabled?(:ai_flow_trigger_chaining, project.root_ancestor) ||
          ::Ai::FlowTriggers::CallerContext.authorized_parent_workflow_for_request(user).nil?
      end

      # @param name [String]
      # @return [Boolean]
      # @note A closed status would close the work item after AI planning is on.
      def open_status_of_type?(name)
        root_ancestor = project.root_ancestor
        status = ::WorkItems::Statuses::Finder.new(root_ancestor, { 'name' => name }).find_single_status
        return false unless status&.state == :open

        !!work_item.work_item_type.status_lifecycle_for(root_ancestor.id)&.has_status_id?(status.id)
      end

      def current_status_name
        work_item.status_with_fallback&.name
      end

      def software_factory_automation?
        work_item_automations.any? do |trigger|
          work_item_rules(trigger).any? do |rule|
            rule['field'] == 'software_factory_enabled' && Array(rule['value']).include?(true)
          end
        end
      end

      def status_automation_ran?
        ids = filtered_automations.filter_map do |trigger|
          trigger.id if work_item_rules(trigger).any? { |rule| rule['field'] == 'status.name' }
        end

        ids.any? && ::Ai::DuoWorkflows::Workflow.for_issue(work_item).where(trigger_flow_trigger_id: ids).exists?
      end

      # @return [Array<Ai::FlowTrigger>]
      # @note An automation without a work item filter starts on every change, so it is not a factory stage.
      def filtered_automations
        work_item_automations.select { |trigger| trigger.filter['work_item'].present? }
      end

      # @param trigger [Ai::FlowTrigger]
      # @return [Array<Hash>]
      # @note Rules in nested rule groups count too, as the trigger worker evaluates them.
      def work_item_rules(trigger)
        trigger.leaf_rules('work_item')
      end

      # @return [Array<Ai::FlowTrigger>]
      # @note The trigger worker selects the automations in the same way.
      def work_item_automations
        return [] unless project

        ::Ai::FlowTrigger.applicable_to_project(project, triggered_on: :work_item)
          .preload(ai_catalog_item_consumer: :item)
          .to_a
      end
      strong_memoize_attr :work_item_automations

      def error(message, reason)
        ServiceResponse.error(message: message, reason: reason)
      end

      def not_available_message
        s_('DapSoftwareFactory|The Software Factory is not available for this work item.')
      end

      def closed_message
        s_('DapSoftwareFactory|Reopen the work item, then send it to the Software Factory.')
      end

      def in_factory_message
        s_('DapSoftwareFactory|The work item is already in the Software Factory.')
      end

      def flow_without_chaining_message
        s_('DapSoftwareFactory|This flow cannot start other flows, so it cannot send the work item.')
      end

      def invalid_file_message
        format(s_('DapSoftwareFactory|Fix the errors in %{path} on the default branch, ' \
          'then send the work item again.'), path: ::Gitlab::Ai::DapFactory::Configuration::PATH)
      end

      def not_set_up_message
        format(s_('DapSoftwareFactory|Set the triage status in %{path} on the default branch.'),
          path: ::Gitlab::Ai::DapFactory::Configuration::PATH)
      end

      def invalid_status_message
        format(s_('DapSoftwareFactory|The triage status %{status} is not an open status of this work item type.'),
          status: triage_status)
      end

      def status_unchanged_message
        format(s_('DapSoftwareFactory|The work item already has the triage status %{status}. ' \
          'Change the status, then send the work item again.'), status: triage_status)
      end

      def no_automation_message
        format(s_('DapSoftwareFactory|No active automation starts on the triage status %{status}.'),
          status: triage_status)
      end
    end
  end
end
