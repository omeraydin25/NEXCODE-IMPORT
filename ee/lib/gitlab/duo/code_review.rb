# frozen_string_literal: true

module Gitlab
  module Duo
    module CodeReview
      extend Availability

      LITE_LEVEL = 'lite'
      STANDARD_LEVEL = 'standard'
      LEVELS = [LITE_LEVEL, STANDARD_LEVEL].freeze
      LEVELS_BY_FLOW_ID = { 'code_review' => :lite, 'standard_code_review' => :standard }.freeze
      LEVEL_VALUES = { LITE_LEVEL => 0, STANDARD_LEVEL => 1 }.freeze

      module_function

      def enabled?(user:, container:)
        ModeResolver.new(user: user, container: container).enabled?
      end

      def allowed_for_merge_request?(user:, merge_request:)
        enabled?(user: user, container: merge_request.project) && Ability.allowed?(user, :create_note, merge_request)
      end

      def mode(user:, container:)
        ModeResolver.new(user: user, container: container).mode
      end

      def dap?(user:, container:)
        mode(user:, container:) == :dap
      end

      def standard_available?(project:)
        standard_unavailable_reason(project: project).nil?
      end

      # @param project [Project, nil]
      # @return [Symbol, nil] what blocks Standard reviews, or nil when they are available
      # @note The flag is the kill switch; the root group's beta setting and the project's
      #   cascading setting decide where Standard reviews are available.
      def standard_unavailable_reason(project:)
        return :no_project unless project
        return :feature_disabled unless ::Feature.enabled?(:duo_code_review_standard_flow, project.root_ancestor)
        return :beta_flows_disabled unless project.root_ancestor.duo_beta_flows_enabled?

        :depth_not_allowed unless project.duo_code_review_depth_allowed
      end

      # The level of the code review flow that actually ran, as recorded by DWS.
      def level_for(workflow)
        return if workflow.flow_metadata_json.blank?

        metadata = ::Gitlab::Json.safe_parse(workflow.flow_metadata_json)
        LEVELS_BY_FLOW_ID[metadata['flow_id']] if metadata.is_a?(Hash)
      end
    end
  end
end
