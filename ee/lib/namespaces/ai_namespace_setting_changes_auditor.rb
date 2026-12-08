# frozen_string_literal: true

module Namespaces
  class AiNamespaceSettingChangesAuditor < ::AuditEvents::BaseChangesAuditor
    EVENT_NAME_PER_COLUMN = {
      duo_agent_platform_enabled: 'duo_agent_platform_enabled_updated',
      duo_workflow_mcp_enabled: 'duo_workflow_mcp_enabled_updated',
      prompt_injection_protection_level: 'prompt_injection_protection_level_updated',
      ai_usage_data_collection_enabled: 'ai_usage_data_collection_enabled_updated',
      ai_catalog_restricted_to_group_hierarchy: 'ai_catalog_restricted_to_group_hierarchy_updated',
      web_search_enabled: 'web_search_enabled_updated',
      web_search_denied_domains: 'web_search_denied_domains_updated',
      require_sandbox: 'require_sandbox_updated',
      duo_workflow_file_attachments_enabled: 'duo_workflow_file_attachments_enabled_updated',
      external_agent_audit_event_content_enabled: 'external_agent_audit_event_content_enabled_updated',
      auto_model_routing_enabled: 'auto_model_routing_enabled_updated'
    }.freeze

    def initialize(current_user, ai_namespace_setting, group)
      @group = group

      super(current_user, ai_namespace_setting)
    end

    def execute
      return if model.blank?

      EVENT_NAME_PER_COLUMN.each do |column, event_name|
        audit_changes(column, entity: @group, model: model, event_type: event_name)
      end
    end

    private

    # @note On create, SafelyChangeColumnDefault and a stale schema cache can report a default
    #   nobody set as a change, so a new row that keeps the application default is skipped.
    # @param column [Symbol]
    # @return [Boolean]
    def audit_required?(column)
      return false unless super

      from, to = changes(column)
      from != to
    end

    # @note On create, the original value is the application default, not the database
    #   default a stale schema cache reports.
    # @param column [Symbol]
    # @return [Array]
    def changes(column)
      from, to = super
      from = model.class.column_defaults.fetch(column.to_s, from) if model.previously_new_record?

      [from, to]
    end

    def attributes_from_auditable_model(column)
      from, to = changes(column)

      {
        from: from,
        to: to,
        target_details: @group.full_path
      }
    end
  end
end
