<script>
import { refreshCurrentPageWithAlerts, visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { updateGroupSettings } from 'ee/api/groups_api';
import { createAlert, VARIANT_INFO } from '~/alert';
import { __ } from '~/locale';
import { AVAILABILITY_OPTIONS, ACCESS_LEVEL_EVERYONE_INTEGER } from '../constants';
import AiCommonSettings from '../components/ai_common_settings.vue';
import DuoToolSettingsForm from '../components/duo_tool_settings_form.vue';
import DuoGroupAdditionalContextSection from '../readiness/components/duo_group_additional_context_section.vue';
import DuoWorkflowPromptInjectionForm from '../components/duo_workflow_prompt_injection_form.vue';
import AiUsageDataCollectionForm from '../components/ai_usage_data_collection_form.vue';
import AiCatalogRestrictedToGroupHierarchyForm from '../components/ai_catalog_restricted_to_group_hierarchy_form.vue';
import DuoAuditEventStorageForm from '../components/duo_audit_event_storage_form.vue';
import NetworkAccessSettings from '../components/network_access_settings.vue';
import ExecutionEnvironmentSandboxForm from '../components/execution_environment_sandbox_form.vue';
import DuoWebSearchForm from '../components/duo_web_search_form.vue';
import DuoWorkflowFileAttachmentsForm from '../components/duo_workflow_file_attachments_form.vue';
import { formatSettingsErrorMessage } from '../utils';

export default {
  name: 'AiGroupSettings',
  components: {
    AiCommonSettings,
    DuoToolSettingsForm,
    DuoGroupAdditionalContextSection,
    DuoWorkflowPromptInjectionForm,
    AiUsageDataCollectionForm,
    AiCatalogRestrictedToGroupHierarchyForm,
    DuoAuditEventStorageForm,
    NetworkAccessSettings,
    ExecutionEnvironmentSandboxForm,
    DuoWebSearchForm,
    DuoWorkflowFileAttachmentsForm,
  },
  inject: [
    'duoAvailability',
    'onGeneralSettingsPage',
    'duoWorkflowAvailable',
    'duoWorkflowMcpAvailable',
    'duoWorkflowMcpEnabled',
    'aiUsageDataCollectionAvailable',
    'aiUsageDataCollectionEnabled',
    'aiCatalogRestrictedToGroupHierarchy',
    'aiCatalogRestrictedToGroupHierarchyAvailable',
    'aiAuditEventsStorageEnabled',
    'promptInjectionProtectionLevel',
    'promptInjectionProtectionAvailable',
    'initialWebSearchEnabled',
    'webSearchAvailable',
    'initialDuoWorkflowFileAttachmentsEnabled',
    'duoWorkflowFileAttachmentsAvailable',
    'initialMinimumAccessLevelExecuteAsync',
    'initialMinimumAccessLevelExecuteSync',
    'glFeatures',
    'readinessCardEnabled',
    'groupFullPath',
    'includeRecommendedAllowedDomains',
    'allowAllUnixSockets',
    'allowProjectExtension',
    'requireSandbox',
    'requireSandboxAvailable',
    'initialCodeReviewFlowConsentGiven',
    'initialDuoAgentPlatformEnabled',
    'foundationalAgentsDefaultEnabled',
  ],
  props: {
    redirectPath: {
      type: String,
      required: false,
      default: '',
    },
    updateId: {
      type: String,
      required: true,
    },
  },
  data() {
    return {
      codeReviewFlowConsentGiven: this.initialCodeReviewFlowConsentGiven,
      availability: this.duoAvailability,
      duoWorkflowMcp: this.duoWorkflowMcpEnabled,
      aiUsageDataCollection: this.aiUsageDataCollectionEnabled,
      aiCatalogRestrictedToGroupHierarchyValue: this.aiCatalogRestrictedToGroupHierarchy,
      aiAuditEventsStorage: this.aiAuditEventsStorageEnabled,
      promptInjectionProtection: this.promptInjectionProtectionLevel,
      webSearchEnabled: this.initialWebSearchEnabled,
      duoWorkflowFileAttachmentsEnabled: this.initialDuoWorkflowFileAttachmentsEnabled,
      minimumAccessLevelExecuteAsync: this.initialMinimumAccessLevelExecuteAsync,
      minimumAccessLevelExecuteSync: this.initialMinimumAccessLevelExecuteSync,
      includeRecommendedAllowedDomainsInput: this.includeRecommendedAllowedDomains,
      allowAllUnixSocketsInput: this.allowAllUnixSockets,
      allowProjectExtensionInput: this.allowProjectExtension,
      requireSandboxInput: this.requireSandbox,
    };
  },
  computed: {
    disableConfigCheckboxes() {
      return this.availability === AVAILABILITY_OPTIONS.NEVER_ON;
    },
    hasFormChanged() {
      return (
        this.duoWorkflowMcpEnabled !== this.duoWorkflowMcp ||
        this.aiUsageDataCollectionEnabled !== this.aiUsageDataCollection ||
        this.aiCatalogRestrictedToGroupHierarchy !==
          this.aiCatalogRestrictedToGroupHierarchyValue ||
        this.aiAuditEventsStorageEnabled !== this.aiAuditEventsStorage ||
        this.promptInjectionProtectionLevel !== this.promptInjectionProtection ||
        this.initialWebSearchEnabled !== this.webSearchEnabled ||
        this.initialDuoWorkflowFileAttachmentsEnabled !== this.duoWorkflowFileAttachmentsEnabled ||
        this.includeRecommendedAllowedDomainsInput !== this.includeRecommendedAllowedDomains ||
        this.allowAllUnixSocketsInput !== this.allowAllUnixSockets ||
        this.allowProjectExtensionInput !== this.allowProjectExtension ||
        this.hasRequireSandboxChanged ||
        this.codeReviewFlowConsentGiven !== this.initialCodeReviewFlowConsentGiven
      );
    },
    showWorkflowSettingsForm() {
      return this.duoWorkflowAvailable || this.promptInjectionProtectionAvailable;
    },
    // With the readiness card on, IDE access lives in its Additional context section.
    showAdditionalContextSection() {
      return this.readinessCardEnabled;
    },
    showWebSearchSetting() {
      return Boolean(this.glFeatures.dapWebSearch) && this.webSearchAvailable;
    },
    showDuoWorkflowFileAttachmentsSetting() {
      return (
        Boolean(this.glFeatures.dapWebChatFileAttachments) &&
        this.duoWorkflowFileAttachmentsAvailable
      );
    },
    hasDuoWorkflowMcpChanged() {
      return this.duoWorkflowMcp !== this.duoWorkflowMcpEnabled;
    },
    hasWebSearchEnabledChanged() {
      return this.webSearchEnabled !== this.initialWebSearchEnabled;
    },
    hasDuoWorkflowFileAttachmentsEnabledChanged() {
      return (
        this.duoWorkflowFileAttachmentsEnabled !== this.initialDuoWorkflowFileAttachmentsEnabled
      );
    },
    hasAiUsageDataCollectionChanged() {
      return this.aiUsageDataCollection !== this.aiUsageDataCollectionEnabled;
    },
    hasAiCatalogRestrictedToGroupHierarchyChanged() {
      return (
        this.aiCatalogRestrictedToGroupHierarchyValue !== this.aiCatalogRestrictedToGroupHierarchy
      );
    },
    hasPromptInjectionProtectionChanged() {
      return this.promptInjectionProtection !== this.promptInjectionProtectionLevel;
    },
    hasMinimumAccessLevelExecuteAsyncChanged() {
      return this.minimumAccessLevelExecuteAsync !== this.initialMinimumAccessLevelExecuteAsync;
    },
    hasMinimumAccessLevelExecuteSyncChanged() {
      return this.minimumAccessLevelExecuteSync !== this.initialMinimumAccessLevelExecuteSync;
    },
    hasIncludeRecommendedAllowedChanged() {
      return this.includeRecommendedAllowedDomainsInput !== this.includeRecommendedAllowedDomains;
    },
    hasAllowAllUnixSocketsChanged() {
      return this.allowAllUnixSocketsInput !== this.allowAllUnixSockets;
    },
    hasAllowProjectExtensionChanged() {
      return this.allowProjectExtensionInput !== this.allowProjectExtension;
    },
    hasRequireSandboxChanged() {
      return this.requireSandboxInput !== this.requireSandbox;
    },
  },
  methods: {
    onCodeReviewFlowConsentGiven() {
      this.codeReviewFlowConsentGiven = true;
    },
    async updateSettings({
      duoAvailability,
      duoRemoteFlowsAvailability,
      experimentFeaturesEnabled,
      duoCoreFeaturesEnabled,
      promptCacheEnabled,
      duoFoundationalFlowsAvailability,
      duoCodeSuggestionsAvailability,
      duoScheduledTriggersAvailability,
      duoCustomAgentsAvailability,
      duoCustomFlowsAvailability,
      duoExternalAgentsAvailability,
      foundationalAgentsEnabled,
      foundationalAgentsStatuses,
      selectedFoundationalFlowIds,
      duoAgentPlatformEnabled,
      toolApprovalForSessionAvailability,
      duoAutoModeAvailability,
      autoModelRoutingEnabled,
      namespaceAccessRules,
      minimumAccessLevelExecuteSync,
      minimumAccessLevelExecuteAsync,
      duoTemplateProject,
    }) {
      try {
        // A new agent starts unchecked; saving records that as an explicit opt-out.
        const transformedFoundationalAgentsStatuses = foundationalAgentsStatuses
          ?.filter((agent) => agent.enabled !== null || agent.isNew)
          .map((agent) => ({ ...agent, enabled: agent.enabled ?? false }));

        this.minimumAccessLevelExecuteSync = minimumAccessLevelExecuteSync;
        this.minimumAccessLevelExecuteAsync = minimumAccessLevelExecuteAsync;

        const input = {
          duo_availability: duoAvailability,
          experiment_features_enabled: experimentFeaturesEnabled,
          model_prompt_cache_enabled: promptCacheEnabled,
          duo_remote_flows_availability: duoRemoteFlowsAvailability,
          duo_foundational_flows_availability: duoFoundationalFlowsAvailability,
          duo_code_suggestions_availability: duoCodeSuggestionsAvailability,
          duo_scheduled_automations_availability: duoScheduledTriggersAvailability,
          duo_custom_agents_availability: duoCustomAgentsAvailability,
          duo_custom_flows_availability: duoCustomFlowsAvailability,
          duo_external_agents_availability: duoExternalAgentsAvailability,
          enabled_foundational_flows: selectedFoundationalFlowIds,
          duo_template_project_id: duoTemplateProject?.id ?? null,
          ...(foundationalAgentsStatuses && {
            foundational_agents_statuses: transformedFoundationalAgentsStatuses,
          }),
          tool_approval_for_session_availability: toolApprovalForSessionAvailability,
          duo_auto_mode_availability: duoAutoModeAvailability,
          // Only send changed keys: presence in the jsonb-backed feature_settings
          // marks a setting as explicitly configured.
          ai_settings_attributes: {
            ...(duoAgentPlatformEnabled !== this.initialDuoAgentPlatformEnabled && {
              duo_agent_platform_enabled: duoAgentPlatformEnabled,
            }),
            ...(this.duoWorkflowAvailable &&
              this.hasDuoWorkflowMcpChanged && {
                duo_workflow_mcp_enabled: this.duoWorkflowMcp,
              }),
            ...(this.hasAiUsageDataCollectionChanged && {
              ai_usage_data_collection_enabled: this.aiUsageDataCollection,
            }),
            ...(this.hasAiCatalogRestrictedToGroupHierarchyChanged && {
              ai_catalog_restricted_to_group_hierarchy:
                this.aiCatalogRestrictedToGroupHierarchyValue,
            }),
            ...(this.promptInjectionProtectionAvailable &&
              this.hasPromptInjectionProtectionChanged && {
                prompt_injection_protection_level: this.promptInjectionProtection,
              }),
            ...(this.showWebSearchSetting &&
              this.hasWebSearchEnabledChanged && {
                web_search_enabled: this.webSearchEnabled,
              }),
            ...(this.hasDuoWorkflowFileAttachmentsEnabledChanged && {
              duo_workflow_file_attachments_enabled: this.duoWorkflowFileAttachmentsEnabled,
            }),
            ...(autoModelRoutingEnabled !== undefined && {
              auto_model_routing_enabled: autoModelRoutingEnabled,
            }),
            ...(foundationalAgentsEnabled !== this.foundationalAgentsDefaultEnabled && {
              foundational_agents_default_enabled: foundationalAgentsEnabled,
            }),
            ...(this.hasIncludeRecommendedAllowedChanged && {
              include_recommended_allowed: this.includeRecommendedAllowedDomainsInput,
            }),
            ...(this.hasAllowAllUnixSocketsChanged && {
              allow_all_unix_sockets: this.allowAllUnixSocketsInput,
            }),
            ...(this.hasAllowProjectExtensionChanged && {
              allow_project_extension: this.allowProjectExtensionInput,
            }),
            ...(this.requireSandboxAvailable &&
              this.hasRequireSandboxChanged && {
                require_sandbox: this.requireSandboxInput,
              }),
          },
          ai_audit_events_storage_enabled: this.aiAuditEventsStorage,
        };

        if (this.hasMinimumAccessLevelExecuteSyncChanged) {
          input.ai_settings_attributes.minimum_access_level_execute =
            this.convertMinimumAccessLevelExecuteSync(minimumAccessLevelExecuteSync);
        }

        if (this.hasMinimumAccessLevelExecuteAsyncChanged) {
          input.ai_settings_attributes.minimum_access_level_execute_async =
            minimumAccessLevelExecuteAsync;
        }

        if (this.codeReviewFlowConsentGiven && !this.initialCodeReviewFlowConsentGiven) {
          input.create_code_review_flow_consent = true;
        }

        if (!this.onGeneralSettingsPage) {
          input.duo_core_features_enabled = duoCoreFeaturesEnabled;
          if (namespaceAccessRules !== undefined) {
            input.duo_namespace_access_rules =
              this.formatNamespaceAccessRules(namespaceAccessRules);
          }
        }

        await updateGroupSettings(this.updateId, input);

        const alerts = [
          {
            id: 'organization-group-successfully-updated',
            message: __('Group was successfully updated.'),
            variant: VARIANT_INFO,
          },
        ];

        if (this.onGeneralSettingsPage) {
          // The expanded SettingsBlock already put its anchor in the URL.
          refreshCurrentPageWithAlerts(alerts);
        } else {
          visitUrlWithAlerts(this.redirectPath, alerts);
        }
      } catch (error) {
        createAlert({
          message: formatSettingsErrorMessage(
            error,
            __('An error occurred while saving your settings. Reload the page to try again.'),
          ),
          captureError: true,
          error,
        });
      }
    },
    onAvailabilityChanged(value) {
      this.availability = value;
    },
    onDuoWorkflowMcpChanged(value) {
      this.duoWorkflowMcp = value;
    },
    onAiUsageDataCollectionChanged(value) {
      this.aiUsageDataCollection = value;
    },
    onAiCatalogRestrictedToGroupHierarchyChanged(value) {
      this.aiCatalogRestrictedToGroupHierarchyValue = value;
    },
    onAiAuditEventsStorageChanged(value) {
      this.aiAuditEventsStorage = value;
    },
    onPromptInjectionProtectionChanged(value) {
      this.promptInjectionProtection = value;
    },
    onWebSearchChanged(value) {
      this.webSearchEnabled = value;
    },
    onDuoWorkflowFileAttachmentsChanged(value) {
      this.duoWorkflowFileAttachmentsEnabled = value;
    },
    onIncludeRecommendedAllowedDomainsChanged(value) {
      this.includeRecommendedAllowedDomainsInput = value;
    },
    onAllowAllUnixSocketsChanged(value) {
      this.allowAllUnixSocketsInput = value;
    },
    onAllowProjectExtensionChanged(value) {
      this.allowProjectExtensionInput = value;
    },
    onRequireSandboxChanged(value) {
      this.requireSandboxInput = value;
    },
    formatNamespaceAccessRules(rules) {
      if (!rules) return [];

      return rules.map((rule) => ({
        through_namespace: rule.throughNamespace ? { id: rule.throughNamespace.id } : null,
        features: rule.features,
      }));
    },
    convertMinimumAccessLevelExecuteSync(value) {
      if (value === ACCESS_LEVEL_EVERYONE_INTEGER) {
        return null;
      }

      return value;
    },
  },
};
</script>
<template>
  <ai-common-settings
    :has-parent-form-changed="hasFormChanged"
    @submit="updateSettings"
    @radio-changed="onAvailabilityChanged"
    @code-review-flow-consent-given="onCodeReviewFlowConsentGiven"
  >
    <template
      v-if="showAdditionalContextSection"
      #ai-common-settings-additional-context="{ foundationOn }"
    >
      <duo-group-additional-context-section
        :mcp-available="duoWorkflowMcpAvailable"
        :mcp-enabled="duoWorkflowMcp"
        :foundation-on="foundationOn"
        @mcp-change="onDuoWorkflowMcpChanged"
      />
    </template>
    <template #ai-common-settings-tools="{ sectioned, headingTag }">
      <duo-tool-settings-form
        :is-mcp-enabled="duoWorkflowMcp"
        :show-mcp="duoWorkflowMcpAvailable && !showAdditionalContextSection"
        :sectioned="sectioned"
        :sectioned-heading-tag="headingTag"
        @mcp-change="onDuoWorkflowMcpChanged"
      />
    </template>
    <template #ai-common-settings-data-privacy>
      <ai-usage-data-collection-form
        v-if="aiUsageDataCollectionAvailable"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onAiUsageDataCollectionChanged"
      />
      <ai-catalog-restricted-to-group-hierarchy-form
        v-if="aiCatalogRestrictedToGroupHierarchyAvailable"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onAiCatalogRestrictedToGroupHierarchyChanged"
      />
      <duo-audit-event-storage-form
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onAiAuditEventsStorageChanged"
      />
      <duo-workflow-prompt-injection-form
        v-if="showWorkflowSettingsForm"
        :prompt-injection-protection-level="promptInjectionProtection"
        :show-protection="promptInjectionProtectionAvailable"
        @protection-level-change="onPromptInjectionProtectionChanged"
      />
      <duo-web-search-form
        v-if="showWebSearchSetting"
        :web-search-enabled="webSearchEnabled"
        :disabled-checkbox="disableConfigCheckboxes"
        :group-full-path="groupFullPath"
        @change="onWebSearchChanged"
      />
      <duo-workflow-file-attachments-form
        v-if="showDuoWorkflowFileAttachmentsSetting"
        :duo-workflow-file-attachments-enabled="duoWorkflowFileAttachmentsEnabled"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onDuoWorkflowFileAttachmentsChanged"
      />
      <execution-environment-sandbox-form
        v-if="requireSandboxAvailable"
        :require-sandbox="requireSandboxInput"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onRequireSandboxChanged"
      />
      <network-access-settings
        :group-full-path="groupFullPath"
        :include-recommended-allowed-domains="includeRecommendedAllowedDomainsInput"
        :allow-all-unix-sockets="allowAllUnixSocketsInput"
        :allow-project-extension="allowProjectExtensionInput"
        :disabled-checkbox="disableConfigCheckboxes"
        @include-recommended-allowed-domains-changed="onIncludeRecommendedAllowedDomainsChanged"
        @allow-all-unix-sockets-changed="onAllowAllUnixSocketsChanged"
        @allow-project-extension-changed="onAllowProjectExtensionChanged"
      />
    </template>
  </ai-common-settings>
</template>
