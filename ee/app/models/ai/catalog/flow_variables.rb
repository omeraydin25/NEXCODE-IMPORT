# frozen_string_literal: true

module Ai
  module Catalog
    # The variables a Maintainer set on the flow a workflow runs, as CI variable hashes.
    class FlowVariables
      include Gitlab::Utils::StrongMemoize

      # @note The workload link is created after the job is pending, so this falls back to
      #   the workflow ID that Rails writes into the job definition.
      def self.for_build(build)
        workflow = build.pipeline.workload&.latest_workflow
        workflow ||= begin
          variable = build.yaml_variables.find { |v| v[:key] == ::Ai::DuoWorkflow::RunnerValidator::WORKFLOW_ID_VARIABLE }
          ::Ai::DuoWorkflows::Workflow.find_by_id(variable[:value]) if variable
        end

        new(workflow&.project_id == build.project_id ? workflow : nil)
      end

      def initialize(workflow)
        @workflow = workflow
      end

      def to_runner_variables
        return [] unless variables

        variables.map(&:to_hash_variable)
      end
      strong_memoize_attr :to_runner_variables

      # @note Reads only the key column, so the sandbox allowlist never decrypts a value.
      def keys
        return [] unless variables

        variables.limit(::Ai::Catalog::ItemConsumerVariable::MAX_VARIABLES_PER_CONSUMER).pluck(:key).map(&:to_sym)
      end

      private

      attr_reader :workflow

      def variables
        return unless workflow&.project_id
        return unless Feature.enabled?(:ai_catalog_flow_variables, ::Project.actor_from_id(workflow.project_id))
        # These flows skip setup_script, so a variable could run code a Maintainer cannot otherwise run.
        return if workflow.foundational_flow&.gitlab_hosted_runner_only

        project = workflow.project
        # Start paths set only the version, so fall back to its item.
        item_id = workflow.ai_catalog_item_id || workflow.ai_catalog_item_version&.ai_catalog_item_id
        return unless project && item_id

        item_consumer = project.configured_ai_catalog_items.find_by(ai_catalog_item_id: item_id)
        item_consumer&.variables&.order_by_key_asc
      end
      strong_memoize_attr :variables
    end
  end
end
