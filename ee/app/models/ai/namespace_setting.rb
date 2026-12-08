# frozen_string_literal: true

module Ai
  class NamespaceSetting < ApplicationRecord
    self.table_name = "namespace_ai_settings"

    include HasRolePermissions
    include NormalizesDomainLists
    include SafelyChangeColumnDefault

    attribute :duo_workflow_file_attachments_enabled, default: true
    columns_changing_default :duo_workflow_file_attachments_enabled

    # Settings whose explicit submission is recorded in `configured_at` (key presence = explicitly configured).
    PROVENANCE_TRACKED_SETTINGS = %w[
      duo_workflow_mcp_enabled
      ai_usage_data_collection_enabled
      ai_catalog_restricted_to_group_hierarchy
      web_search_enabled
      prompt_injection_protection_level
      duo_workflow_file_attachments_enabled
    ].freeze

    # Settings that only top-level groups may change.
    TOP_LEVEL_GROUP_SETTINGS = %w[
      ai_catalog_restricted_to_group_hierarchy
      web_search_enabled
      web_search_denied_domains
      duo_workflow_file_attachments_enabled
      external_agent_audit_event_content_enabled
      auto_model_routing_enabled
    ].freeze

    enum :prompt_injection_protection_level, {
      log_only: 0,
      no_checks: 1,
      interrupt: 2
    }

    jsonb_accessor :feature_settings,
      duo_agent_platform_enabled: [:boolean, { default: true }],
      seen_foundational_flow_references: [:string, { array: true, default: [] }],
      seen_foundational_agent_references: [:string, { array: true, default: [] }]

    validates :feature_settings,
      json_schema: { filename: "ai_namespace_setting_feature_settings", size_limit: 64.kilobytes }

    validates :configured_at,
      json_schema: { filename: "ai_namespace_setting_configured_at", size_limit: 64.kilobytes }

    validates :duo_workflow_mcp_enabled, inclusion: { in: [true, false] }
    validates :prompt_injection_protection_level, presence: true
    validates :ai_usage_data_collection_enabled, inclusion: { in: [true, false] }
    validates :ai_catalog_restricted_to_group_hierarchy, inclusion: { in: [true, false] }
    validates :web_search_enabled, inclusion: { in: [true, false] }
    validates :duo_workflow_file_attachments_enabled, inclusion: { in: [true, false] }
    validates :external_agent_audit_event_content_enabled, inclusion: { in: [true, false] }
    # nil means never set, so only an explicit change is validated.
    validates :auto_model_routing_enabled,
      inclusion: { in: [true, false] },
      if: :will_save_change_to_auto_model_routing_enabled?
    validate :validate_top_level_group_settings
    validate :validate_namespace_for_external_agent_service_account, if: :external_agent_service_account_id_changed?
    validate :validate_external_agent_service_account, if: :external_agent_service_account_id_changed?

    belongs_to :namespace, inverse_of: :ai_settings
    # Interim mapping for external agent session tokens, set from the Rails console only.
    belongs_to :external_agent_service_account, class_name: 'User', optional: true

    # Top-level groups with the Foundational agents switch off (or never set: the column is nullable and
    # NULL acts as off) that still run an agent they turned on explicitly. Once the switch gates every
    # agent they would lose it; see ReconcileStatusesService.
    scope :with_foundational_agents_switch_off_and_agent_on, -> do
      joins(:namespace)
        .merge(::Group.top_level)
        .where(foundational_agents_default_enabled: [false, nil])
        .where_exists(
          ::Ai::NamespaceFoundationalAgentStatus.enabled
            .where('namespace_foundational_agent_statuses.namespace_id = namespace_ai_settings.namespace_id')
        )
    end
    scope :preload_namespace_and_foundational_agent_statuses, -> do
      preload(namespace: :foundational_agents_status_records)
    end

    private

    def validate_top_level_group_settings
      changed_settings = TOP_LEVEL_GROUP_SETTINGS.select { |setting| top_level_group_setting_set?(setting) }
      return if changed_settings.empty? || top_level_group_namespace?

      changed_settings.each { |setting| errors.add(setting, _('can only be set for top-level groups')) }
    end

    # @note A process with a stale schema cache compares a new record with the old database
    #   default, so a new record is compared with the application default instead.
    # @param setting [String]
    # @return [Boolean]
    def top_level_group_setting_set?(setting)
      return attribute_changed?(setting) unless new_record?

      self[setting] != self.class.column_defaults[setting]
    end

    def validate_namespace_for_external_agent_service_account
      return if external_agent_service_account_id.nil? || top_level_group_namespace?

      errors.add(:external_agent_service_account_id, _('can only be set for top-level groups'))
    end

    def validate_external_agent_service_account
      return if external_agent_service_account_id.nil? || !top_level_group_namespace?

      account = external_agent_service_account
      unless account&.service_account? && account.composite_identity_enforced?
        errors.add(:external_agent_service_account_id, _('must be a service account with composite identity enabled'))
        return
      end

      errors.add(:external_agent_service_account_id, _('must be active')) unless account.active?

      unless account.provisioned_by_group_id == namespace_id
        errors.add(:external_agent_service_account_id, _('must be provisioned by this group'))
      end

      return unless used_by_flow?(account)

      errors.add(:external_agent_service_account_id,
        _('must not be used by an AI Catalog flow, flow trigger or GitLab Duo Agent Platform workflow'))
    end

    def used_by_flow?(account)
      ::Ai::Catalog::ItemConsumer.for_service_account(account.id).exists? ||
        ::Ai::FlowTrigger.where(user_id: account.id).exists? ||
        ::Ai::DuoWorkflows::Workflow.where(service_account_id: account.id).exists?
    end

    def top_level_group_namespace?
      namespace&.root? && namespace.group_namespace?
    end
  end
end
