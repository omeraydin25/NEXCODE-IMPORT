# frozen_string_literal: true

module Govern
  module PolicyEngine
    # Records each policy that made a Duo Agent Platform tool call ask or deny as an
    # ai_tool_call_policy_matched AI audit event on the call's Duo workflow. The details
    # follow the events glab reports, without the command or file path.
    class ToolCallAuditEventService
      include ::Gitlab::Utils::StrongMemoize

      EVENT_NAME = 'ai_tool_call_policy_matched'
      DUO_AGENT_PLATFORM_HARNESS = 'duo-agent-platform'

      # @param project [Project] the project the tool call was evaluated for
      # @param actor [User] the user the request authenticated as
      # @param tool_call [Hash] the declared tool call, with string keys
      # @param verdict [Govern::PolicyEngine::ToolCallGate::Verdict]
      def initialize(project:, actor:, tool_call:, verdict:)
        @project = project
        @actor = actor
        @tool_call = tool_call
        @verdict = verdict
      end

      # @return [void]
      # @note A failure is tracked rather than raised, so it never changes the decision.
      def execute
        return unless verdict.matches.any?
        return unless workflow && stored_or_streamed?

        events = verdict.matches.map { |match| job_attributes(match) }
        ::Ai::DuoWorkflows::ProcessAuditEventsWorker.perform_async(events)
        nil
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(e, project_id: project.id)
        nil
      end

      private

      attr_reader :project, :actor, :tool_call, :verdict

      # @note DWS sends its workflow ID as the session ID.
      def workflow
        return unless tool_call['harness'] == DUO_AGENT_PLATFORM_HARNESS

        workflow_id = Integer(tool_call['session_id'], 10, exception: false)
        return unless workflow_id

        ::Ai::DuoWorkflows::Workflow.for_project(project).for_user(actor.id).find_by_id(workflow_id)
      end
      strong_memoize_attr :workflow

      def stored_or_streamed?
        ::AuditEvents::AiAuditEvents::Settings.storage_enabled?(project) ||
          ::AuditEvents::AiAuditEvents::Settings.streaming_enabled?(project.organization)
      end

      # @note Sidekiq only takes native JSON, so the typecast values go back to strings.
      def job_attributes(match)
        audit_event(match).attributes.tap do |attrs|
          attrs['created_at'] = attrs['created_at'].iso8601(6)
          attrs['ip_address'] = attrs['ip_address']&.to_s
          attrs['details'] = attrs['details'].as_json
        end
      end

      def audit_event(match)
        ::AuditEvents::AiAuditEvent.new(
          cloud_event_id: SecureRandom.uuid,
          created_at: Time.current,
          author_id: author.id,
          project_id: project.id,
          workflow_id: workflow.id,
          event_name: EVENT_NAME,
          ip_address: ip_address,
          details: details(match)
        )
      end

      def details(match)
        {
          'agent_name' => DUO_AGENT_PLATFORM_HARNESS,
          'policy_id' => match.policy.id,
          'policy_version' => match.policy.version,
          'policy_name' => match.policy.name,
          'policy_mode' => match.policy.mode,
          'policy_action' => match.action_type,
          'policy_decision' => match.decision,
          'decision' => verdict.decision,
          'tool_name' => tool_call.dig('tool', 'name'),
          'target' => tool_call.dig('tool', 'facet'),
          'tool_call_id' => tool_call['tool_call_id'],
          'file_operation' => tool_call.dig('file', 'operation'),
          'mcp_server' => tool_call.dig('mcp', 'server'),
          'mcp_tool' => tool_call.dig('mcp', 'tool'),
          'ip_address' => ip_address&.to_s
        }.merge(human_author_details).compact
      end

      # @note DWS relays the call from its own address, so this falls back to the user's sign-in IP,
      #   as Ai::DuoWorkflows::IngestAuditEventsService does for the workflow's other events.
      def ip_address
        actor.current_sign_in_ip
      end

      def human_author_details
        return {} if author == actor

        {
          'human_author_id' => actor.id,
          'human_author_name' => actor.name,
          'human_author_username' => actor.username
        }
      end

      def author
        ::Gitlab::Auth::Identity.resolve_composite_identity_actor(actor) || actor
      end
      strong_memoize_attr :author
    end
  end
end
