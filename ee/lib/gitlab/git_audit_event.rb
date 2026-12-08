# frozen_string_literal: true

module Gitlab
  class GitAuditEvent # rubocop:disable Gitlab/NamespacedClass
    EVENT_NAME = 'repository_git_operation'

    # Stands in for the audit event when asking the streamers whether any
    # destination would receive it. They only read the root group.
    StreamTarget = Struct.new(:root_group_entity)

    attr_reader :project, :author, :request

    def initialize(player, project, request = nil)
      @project = project
      @author = player.is_a?(::API::Support::GitAccessActor) ? player.resolved_identity : player
      @request = request
    end

    def enabled?
      return false if author.blank? || project.blank?
      return true if ::Feature.disabled?(:skip_unstreamed_git_audit_callbacks, project)

      streamable?
    end

    def send_audit_event(message)
      return if author.blank? || project.blank?

      ip_address = message.delete(:ip_address) if message.is_a?(Hash)

      additional_details = {}
      additional_details[:user_agent] = Gitlab::Audit::Sanitizer.sanitize_user_agent(request.user_agent) if request

      audit_context = {
        name: EVENT_NAME,
        stream_only: true,
        author: author,
        scope: project,
        target: project,
        message: message,
        additional_details: additional_details
      }

      audit_context[:ip_address] = ip_address if ip_address

      ::Gitlab::Audit::Auditor.audit(audit_context)
    end

    private

    # @note Mirrors AuditEvents::CommonAuditEventStreamable#can_stream_to_external_destination?,
    #   so Workhorse and GitLab Shell skip a callback that would stream nothing.
    # @return [Boolean]
    def streamable?
      return false if ::Gitlab::SilentMode.enabled?

      target = StreamTarget.new(project.group&.root_ancestor)

      ::AuditEvents::ExternalDestinationStreamer.new(EVENT_NAME, target).streamable?
    end
  end
end
