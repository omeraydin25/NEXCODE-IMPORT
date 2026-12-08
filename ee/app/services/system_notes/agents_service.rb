# frozen_string_literal: true

module SystemNotes # rubocop:disable Gitlab/BoundedContexts -- SystemNotes module already exists and holds the other services
  class AgentsService < ::SystemNotes::BaseService
    include ::Ai::DuoWorkflows::Concerns::LinkArtifact

    SESSION_ACTIONS = {
      'duo_agent_started' => 'started',
      'duo_agent_completed' => 'completed',
      'duo_agent_failed' => 'failed',
      'duo_agent_stopped' => 'stopped'
    }.freeze

    def self.session_action(note)
      SESSION_ACTIONS[note.system_note_metadata&.action]
    end

    def self.session_failure_reason(note)
      return unless session_action(note) == 'failed'

      body = note.note.to_s
      cause = ::Gitlab::I18n.with_default_locale do
        failure_causes.find { |candidate| body.end_with?(" · #{failure_cause_message(candidate)}") }
      end

      failure_cause_message(cause) if cause
    end

    # Called when a new agent session is started
    #
    # trigger_source - Who/what triggered the session. Can be a User object or a String (default: 'User')
    # note_author - The user stored as the note author (optional): the session's human, or its service
    #   account when the flag is off. When nil, no system note is created since Note requires a valid author.
    #
    # Example Note text:
    #
    # "started session [123](session_url) triggered by @jane_doe"
    #
    # Returns the created Note object, or nil if no valid author is available
    def agent_session_started(workflow, trigger_source, note_author)
      return unless note_author

      session_link = create_session_link(workflow.id)
      trigger_source_reference = format_trigger_source(trigger_source)

      body = "started session #{session_link}"

      body += " triggered by #{trigger_source_reference}" if trigger_source.present?

      create_session_note(workflow, note_author, body, action: 'duo_agent_started')
    end

    # Called when a Duo agent session is completed
    #
    # workflow - The completed session
    # note_author - The user stored as the note author (optional): the session's human, or its service
    #   account when the flag is off. When nil, no system note is created since Note requires a valid author.
    #
    # Example Note text:
    #
    # "completed session [123](session_url)"
    #
    # Returns the created Note object, or nil if no valid author is available
    def agent_session_completed(workflow, note_author)
      return unless note_author

      session_link = create_session_link(workflow.id)

      body = "completed session #{session_link}"

      create_session_note(workflow, note_author, body, action: 'duo_agent_completed')
    end

    # Called when a Duo agent session fails
    #
    # workflow - The failed session
    # note_author - The user stored as the note author (optional): the session's human, or its service
    #   account when the flag is off. When nil, no system note is created since Note requires a valid author.
    #
    # Example Note text:
    #
    # "failed Developer session [123](session_url)", followed by a middle dot and the cause when there is one
    #
    # Returns the created Note object, or nil if no valid author is available
    def agent_session_failed(workflow, note_author)
      cause = ::Gitlab::I18n.with_default_locale { workflow.failure_cause }

      create_session_end_note(workflow, note_author, 'failed', cause, 'duo_agent_failed')
    end

    # Called when a Duo agent session is stopped
    #
    # Example Note text:
    #
    # "stopped Developer session [123](session_url)"
    #
    # Returns the created Note object, or nil if no valid author is available
    def agent_session_stopped(workflow, note_author)
      create_session_end_note(workflow, note_author, 'stopped', nil, 'duo_agent_stopped')
    end

    def self.failure_causes
      ::Ai::DuoWorkflows::Workflow::FAILURE_MAPPING.values.filter_map { |mapping| mapping[:cause] }.uniq
    end
    private_class_method :failure_causes

    def self.failure_cause_message(cause)
      ::Ai::FoundationalFlowMessages.public_send(cause) # rubocop:disable GitlabSecurity/PublicSend -- cause comes from the frozen FAILURE_MAPPING
    end
    private_class_method :failure_cause_message

    private

    # The note is stored once, so it is written in the default language, not the acting user's.
    def create_session_end_note(workflow, note_author, state, cause, action)
      return unless note_author

      session_link = create_session_link(workflow.id)
      flow_name = ::Gitlab::I18n.with_default_locale { session_flow_name(workflow) }
      body = session_end_text(flow_name, state, session_link)
      body += " · #{cause}" if cause.present?

      create_session_note(workflow, note_author, body, action: action)
    end

    def create_session_note(workflow, note_author, body, action:)
      create_note(NoteSummary.new(noteable, project, note_author, body, action: action)).tap do |note|
        link_artifact(workflow, note, link_type: :session_event) if note.persisted?
      end
    end

    def session_end_text(flow_name, state, session_link)
      return "#{state} session #{session_link}" if flow_name.blank?

      escaped_name = Banzai::Filter::MarkdownEngines::GlfmMarkdown.escape_plain_text(flow_name)
      "#{state} #{escaped_name} session #{session_link}"
    end

    def session_flow_name(workflow)
      workflow.foundational_flow&.translated_display_name ||
        workflow.ai_catalog_item_version&.item&.name
    end

    def create_session_link(session_id)
      session_id = ERB::Util.html_escape(session_id)

      return session_id.to_s unless project

      session_url = "#{project.web_url}/-/automate/agent-sessions/#{session_id}"

      "[#{session_id}](#{session_url})"
    end

    # Formats a trigger source into a user reference or escaped string.
    #
    # For User objects this emits a `@username` reference (the same form
    # "requested review from @user" notes use) so Banzai renders it as a
    # linked user mention with the member popover, rather than a plain
    # full-name profile link.
    #
    # @param trigger_source [User, String] The trigger source to format
    # @return [String] User reference (@username) for User objects, escaped string otherwise
    #
    # Examples:
    #   format_trigger_source(user)     # => "@jane_doe"
    #   format_trigger_source("agent") # => "agent"
    def format_trigger_source(trigger_source)
      if trigger_source.is_a?(User)
        trigger_source.to_reference
      else
        ERB::Util.html_escape(trigger_source.to_s)
      end
    end
  end
end
