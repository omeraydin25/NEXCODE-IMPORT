# frozen_string_literal: true

module Ai
  module ExternalAgents
    module Sessions
      # Records the start, end or resume of an external agent session as an AI audit event, with the
      # session's agent version, glab version, sync type and agent identity, so a reader of the
      # audit trail sees session boundaries and context without looking up the session.
      # ProcessAuditEventsWorker applies the storage and streaming settings, as for the
      # session's other events. External agent sessions always belong to a project.
      class AuditEventService
        EVENT_NAMES = {
          started: 'ai_agent_session_started',
          ended: 'ai_agent_session_ended',
          resumed: 'ai_agent_session_resumed'
        }.freeze

        EVENT_ID_PREFIX = 'external_agent_session'

        # @param session [Ai::Governance::Session]
        # @param kind [Symbol] a key of EVENT_NAMES
        # @param occurred_at [Time, nil] required for :resumed, which the session has no column for
        def initialize(session:, kind:, occurred_at: nil)
          raise ArgumentError, "unknown session audit event kind: #{kind.inspect}" unless EVENT_NAMES.key?(kind)
          raise ArgumentError, 'a resume needs occurred_at' if kind == :resumed && occurred_at.nil?

          @session = session
          @kind = kind
          @occurred_at = occurred_at
        end

        # The session is already saved when this runs, so a failure is tracked rather than
        # raised: raising would fail the request, and its retry would skip the event anyway.
        def execute
          return unless stored_or_streamed?

          ::Ai::DuoWorkflows::ProcessAuditEventsWorker.perform_async([job_attributes])
        rescue StandardError => e
          ::Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
            e, ai_governance_session_id: session.id, kind: kind
          )
        end

        private

        attr_reader :session, :kind

        # Sidekiq only takes native JSON, so the typecast values go back to strings. The worker
        # rebuilds the record, which typecasts them again.
        def job_attributes
          audit_event.attributes.tap do |attrs|
            attrs['created_at'] = attrs['created_at'].iso8601(6)
            attrs['ip_address'] = attrs['ip_address']&.to_s
            attrs['details'] = attrs['details'].as_json
          end
        end

        def audit_event
          ::AuditEvents::AiAuditEvent.new(
            cloud_event_id: event_id,
            created_at: occurred_at,
            author_id: session.user_id,
            ai_governance_session_id: session.id,
            project_id: session.project_id,
            event_name: EVENT_NAMES.fetch(kind),
            ip_address: ip_address,
            details: details
          )
        end

        # Derived from the session and kind as a safety net: the callers emit each event once, and
        # if one is ever emitted twice it is stored once. A reopened session ends and resumes
        # again, so those events also take their time to stay apart.
        def event_id
          name = kind == :started ? kind : "#{kind}:#{occurred_at.utc.iso8601(6)}"

          Digest::UUID.uuid_v5(::Gitlab::GlobalAnonymousId.instance_uuid, "#{EVENT_ID_PREFIX}:#{session.id}:#{name}")
        end

        def occurred_at
          @occurred_at ||= kind == :started ? session.session_started_at : session.session_finished_at
        end

        # External agents call the API from the user's machine, so the request's IP is theirs.
        def ip_address
          ::Gitlab::RequestContext.instance.client_ip
        end

        def details
          {
            'agent_name' => session.agent_type,
            'agent_version' => session.agent_version,
            'glab_version' => session.glab_version,
            'sync_type' => session.sync_type,
            'agent_identity_id' => session.agent_identity_id,
            'status' => (session.status if kind == :ended),
            'ip_address' => ip_address
          }.compact
        end

        def stored_or_streamed?
          ::AuditEvents::AiAuditEvents::Settings.storage_enabled?(session.project) ||
            ::AuditEvents::AiAuditEvents::Settings.streaming_enabled?(session.project.organization)
        end
      end
    end
  end
end
