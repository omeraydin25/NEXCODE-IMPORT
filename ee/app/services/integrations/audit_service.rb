# frozen_string_literal: true

module Integrations
  # Records an audit event when an integration is created, updated or deleted.
  class AuditService
    ACTIONS = %i[created updated deleted].freeze

    # @param integration [Integration]
    # @param author [User]
    # @param action [Symbol, nil] one of ACTIONS. When nil, the last save decides between
    #   `:created` and `:updated`.
    def initialize(integration:, author:, action: nil)
      @integration = integration
      @author = author
      @action = action || saved_action
    end

    # @return [void]
    def execute
      raise ArgumentError, "Unknown action: #{action}" unless ACTIONS.include?(action)

      ::Gitlab::Audit::Auditor.audit(
        name: "integration_#{action}",
        author: author,
        scope: scope,
        target: scope,
        message: "#{title} integration was #{action}"
      )

      nil
    end

    private

    attr_reader :integration, :author, :action

    def saved_action
      integration.previously_new_record? ? :created : :updated
    end

    # @note Audit messages are stored, so they must not follow the author's locale.
    def title
      ::Gitlab::I18n.with_default_locale { integration.class.title }
    end

    def scope
      @scope ||= integration.parent || ::Gitlab::Audit::InstanceScope.new
    end
  end
end
