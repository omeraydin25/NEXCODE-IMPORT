# frozen_string_literal: true

module Ai
  module ToolRules
    # Resolves the admin tool rules that govern a Duo Workflow session. Shared by the session
    # token claim and the session approval check, so both resolve rules the same way.
    class SessionPolicyService
      EMPTY_TOOL_POLICIES = {
        pre_approved_tools: [].freeze, denied_tools: [].freeze, ask_tools: [].freeze
      }.freeze

      # @param user [User, nil] the session's acting user, see ResolutionService
      def initialize(container:, surface:, user: nil)
        @container = container
        @surface = surface
        @user = user
      end

      # @return [Hash] the ResolutionService payload, or EMPTY_TOOL_POLICIES when there is no
      #   container or the session is ungoverned
      # @raise [ResolutionService::UnresolvedError] when resolution fails for a governed session
      def execute
        return EMPTY_TOOL_POLICIES unless @container
        return EMPTY_TOOL_POLICIES if GovernanceSurface.ungoverned?(@surface)

        result = ResolutionService.new(
          namespace: @container.root_ancestor,
          surface: @surface,
          project: @container.is_a?(::Project) ? @container : nil,
          user: @user
        ).execute

        raise ResolutionService::UnresolvedError, result.message unless result.success?

        result.payload
      end
    end
  end
end
