# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # The verdict of the tool rules of every project and group a Duo Workflow tool call names,
    # together with the session's own container. It can only add refusals to the session claim:
    # the Duo Workflow Service acts on DENY and never pre-approves from ALLOW.
    class ToolCallGovernanceService
      include ::Gitlab::Utils::StrongMemoize

      Permissions = ::Ai::ToolRules::Permissions

      # @param workflow [Ai::DuoWorkflows::Workflow]
      # @param current_user [User]
      # @param tool_name [String]
      # @param tool_call_args [String] the tool call's arguments as JSON
      def initialize(workflow:, current_user:, tool_name:, tool_call_args:)
        @workflow = workflow
        @current_user = current_user
        @tool_name = tool_name
        @tool_call_args = tool_call_args
      end

      # @return [ServiceResponse] payload `permission`, plus `governing_container` and `message` on a deny
      def execute
        return verdict(Permissions::ALLOW) unless enabled?
        return verdict(Permissions::ALLOW) if ungoverned_in?(session_container)

        # DWS checks targets only for writes, so a read's target rules would be readable but never enforced.
        return verdict_for([session_container]) if read_tool?

        targets = readable(target_containers)
        return unresolved_target if targets.empty?

        verdict_for([session_container, *targets.reject { |target| ungoverned_in?(target) }].compact)
      end

      private

      attr_reader :workflow, :current_user, :tool_name, :tool_call_args

      # @return [Boolean]
      def enabled?
        ::Feature.enabled?(:duo_workflow_target_tool_governance, session_container.root_ancestor)
      end

      # @param containers [Array<Project, Group>]
      # @return [ServiceResponse]
      # @note The one place a call's verdict is decided.
      def verdict_for(containers)
        governances = containers.group_by { |container| surface_in(container) }.map do |surface, governed|
          ::Ai::ToolRules::DuoWorkflowTargetGovernance.new(governed, include_projects: false, surface: surface)
        end
        permission = most_restrictive(governances.filter_map { |governance| governance.permission_for(tool_name) })
        # Only a DENY from a target is acted on, so a target's ASK reads as ALLOW. This keeps its rules,
        # otherwise readable only from Maintainer up, from being probed one tool at a time.
        return verdict(session_permission) if permission == Permissions::ASK
        return verdict(permission) unless permission == Permissions::DENY

        denier = readable(governances.filter_map { |governance| governance.denied_by(tool_name) }).first
        verdict(permission, governing_container: denier, message: denied_message(denier))
      end

      # @return [String]
      def session_permission
        governance = ::Ai::ToolRules::DuoWorkflowTargetGovernance.new(
          session_container, include_projects: false, surface: surface_in(session_container)
        )
        most_restrictive([governance.permission_for(tool_name)].compact)
      end

      # @param permissions [Array<String>]
      # @return [String]
      def most_restrictive(permissions)
        permissions.max_by { |permission| Permissions::RESTRICTIVENESS.fetch(permission.to_s, -1) } ||
          Permissions::ALLOW
      end

      # @param permission [String]
      # @param governing_container [Project, Group, nil]
      # @param message [String, nil]
      # @return [ServiceResponse]
      def verdict(permission, governing_container: nil, message: nil)
        ServiceResponse.success(
          payload: { permission: permission, governing_container: governing_container, message: message }
        )
      end

      # @return [ServiceResponse]
      # @note Not found and not readable give the same answer, so the verdict can't reveal a private project.
      def unresolved_target
        verdict(
          Permissions::DENY,
          message: format(
            '%{tool_name} must name a project or group you can access, by its URL, path, or ID, ' \
              'so that its AI tool rules can be checked.',
            tool_name: tool_name
          )
        )
      end

      # @param container [Project, Group, nil]
      # @return [String]
      def denied_message(container)
        return format('%{tool_name} is denied by AI tool rules.', tool_name: tool_name) unless container

        format('%{tool_name} is denied by the AI tool rules of %{path}.',
          tool_name: tool_name, path: container.full_path)
      end

      # @return [Array<Project, Group>]
      def target_containers
        arguments = parsed_arguments
        return [] unless arguments

        ToolCallTargetResolver.new.containers(arguments)
      rescue ArgumentError
        []
      end

      # @return [Hash, nil]
      def parsed_arguments
        arguments = ::Gitlab::Json::SafeParser.parse(tool_call_args)
        arguments if arguments.is_a?(Hash)
      rescue JSON::ParserError
        nil
      end

      # @param containers [Array<Project, Group>]
      # @return [Array<Project, Group>]
      def readable(containers)
        containers.uniq.select do |container|
          ability = container.is_a?(::Project) ? :read_project : :read_group
          ::Ability.allowed?(current_user, ability, container)
        end
      end

      # @return [Boolean]
      def read_tool?
        ::Ai::ToolRules::Registry.action_type_of(tool_name) == :read
      end

      # @return [Project, Namespace, nil]
      def session_container
        workflow.resource_parent
      end
      strong_memoize_attr :session_container

      # @param container [Project, Group]
      # @return [Boolean]
      # @note A top-level group with local governance off doesn't govern its own local sessions either.
      def ungoverned_in?(container)
        ::Ai::ToolRules::GovernanceSurface.ungoverned?(surface_in(container))
      end

      # @param container [Project, Group]
      # @return [Symbol]
      # @note Each container is judged on the surface this session would have under its own top-level group,
      #   resolved as the session claim resolves it, so a column only the target has turned on still applies.
      def surface_in(container)
        strong_memoize_with(:surface_in, container.root_ancestor) do
          ::Ai::ToolRules::GovernanceSurface.from_workflow(workflow, container: container)
        end
      end
    end
  end
end
