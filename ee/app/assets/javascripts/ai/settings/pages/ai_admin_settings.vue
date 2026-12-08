<script>
import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { updateApplicationSettings } from '~/rest_api';
import axios from '~/lib/utils/axios_utils';
import { createAlert, VARIANT_INFO } from '~/alert';
import { __, s__ } from '~/locale';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  AVAILABILITY_OPTIONS,
  ACCESS_LEVELS_WITH_EVERYONE_AND_ADMIN,
  AI_GATEWAY_TIMEOUT_SECONDS_DEFAULT,
} from '../constants';
import AiCommonSettings from '../components/ai_common_settings.vue';
import CodeSuggestionsConnectionForm from '../components/code_suggestions_connection_form.vue';
import DuoExpandedLoggingForm from '../components/duo_expanded_logging_form.vue';
import DuoAuditEventStreamingForm from '../components/duo_audit_event_streaming_form.vue';
import DuoTokenUsageTrackingForm from '../components/duo_token_usage_tracking_form.vue';
import DuoChatHistoryExpirationForm from '../components/duo_chat_history_expiration.vue';
import AiModelsForm from '../components/ai_models_form.vue';
import AiGatewayUrlInputForm from '../components/ai_gateway_url_input_form.vue';
import AiGatewayTimeoutInputForm from '../components/ai_gateway_timeout_input_form.vue';
import DuoAgentPlatformServiceUrlInputForm from '../components/duo_agent_platform_service_url_input_form.vue';
import DuoAgentPlatformSecurityForm from '../components/duo_agent_platform_security_form.vue';
import MissingSelfHostedModelsAlert from '../components/missing_self_hosted_models_alert.vue';
import getDuoSettingsQuery from '../../graphql/get_ai_settings.query.graphql';
import NetworkAccessSettings from '../components/network_access_settings.vue';
import ExecutionEnvironmentSandboxForm from '../components/execution_environment_sandbox_form.vue';
import DuoWorkflowFileAttachmentsForm from '../components/duo_workflow_file_attachments_form.vue';
import DuoWebSearchForm from '../components/duo_web_search_form.vue';
import updateAiSettingsMutation from '../../graphql/update_ai_settings.mutation.graphql';

export default {
  name: 'AiAdminSettings',
  components: {
    AiCommonSettings,
    AiGatewayUrlInputForm,
    AiGatewayTimeoutInputForm,
    DuoAgentPlatformServiceUrlInputForm,
    DuoAgentPlatformSecurityForm,
    MissingSelfHostedModelsAlert,
    NetworkAccessSettings,
    ExecutionEnvironmentSandboxForm,
    DuoWebSearchForm,
    AiModelsForm,
    CodeSuggestionsConnectionForm,
    DuoExpandedLoggingForm,
    DuoAuditEventStreamingForm,
    DuoTokenUsageTrackingForm,
    DuoChatHistoryExpirationForm,
    DuoWorkflowFileAttachmentsForm,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: [
    'duoAvailability',
    'disabledDirectConnectionMethod',
    'betaSelfHostedModelsEnabled',
    'toggleBetaModelsPath',
    'canUpdateSelfHostedModelSettings',
    'canManageAigwTimeout',
    'canConfigureAiLogging',
    'duoInstanceModelSelectionPath',
    'showGitlabManagedModelAlert',
    'exposeDuoAgentPlatformServiceUrl',
    'enabledExpandedLogging',
    'aiAuditEventsStreamingEnabled',
    'showAiAuditEventsStreamingSetting',
    'duoTokenUsageTrackingEnabled',
    'duoChatExpirationDays',
    'duoChatExpirationColumn',
    'duoCoreFeaturesEnabled',
    'initialDuoCliEnabled',
    'initialMinimumAccessLevelExecuteAsync',
    'initialMinimumAccessLevelExecuteSync',
    'initialDuoTemplateProject',
    'includeRecommendedAllowedDomains',
    'allowAllUnixSockets',
    'allowProjectExtension',
    'requireSandbox',
    'initialDuoWorkflowFileAttachmentsEnabled',
    'initialWebSearchEnabled',
  ],
  provide: {
    isSaaS: false,
  },
  props: {
    redirectPath: {
      type: String,
      required: false,
      default: '',
    },
    duoProVisible: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      availability: this.duoAvailability,
      isLoading: false,
      disabledConnection: this.disabledDirectConnectionMethod,
      aiModelsEnabled: this.betaSelfHostedModelsEnabled,
      aiGatewayUrlInput: '',
      aiGatewayTimeoutSecondsInput: AI_GATEWAY_TIMEOUT_SECONDS_DEFAULT,
      duoAgentPlatformServiceUrlInput: '',
      selfHostedDuoAgentPlatformServiceSecureInput: false,
      expandedLogging: this.enabledExpandedLogging,
      auditEventStreamingEnabled: this.aiAuditEventsStreamingEnabled,
      tokenUsageTrackingEnabled: this.duoTokenUsageTrackingEnabled,
      chatExpirationDays: this.duoChatExpirationDays,
      chatExpirationColumn: this.duoChatExpirationColumn,
      areDuoCoreFeaturesEnabled: this.duoCoreFeaturesEnabled,
      isDuoCliEnabled: this.initialDuoCliEnabled,
      autoModelRoutingEnabled: undefined,
      minimumAccessLevelExecuteAsync: this.initialMinimumAccessLevelExecuteAsync,
      minimumAccessLevelExecuteSync: this.initialMinimumAccessLevelExecuteSync,
      duoTemplateProject: this.initialDuoTemplateProject,
      duoSettings: null,
      includeRecommendedAllowedDomainsInput: this.includeRecommendedAllowedDomains,
      allowAllUnixSocketsInput: this.allowAllUnixSockets,
      allowProjectExtensionInput: this.allowProjectExtension,
      requireSandboxInput: this.requireSandbox,
      duoWorkflowFileAttachmentsEnabled: this.initialDuoWorkflowFileAttachmentsEnabled,
      webSearchEnabledInput: this.initialWebSearchEnabled,
    };
  },
  computed: {
    aiGatewayUrl() {
      return this.duoSettings?.aiGatewayUrl ?? '';
    },
    aiGatewayTimeoutSeconds() {
      return this.duoSettings?.aiGatewayTimeoutSeconds ?? AI_GATEWAY_TIMEOUT_SECONDS_DEFAULT;
    },
    duoAgentPlatformServiceUrl() {
      return this.duoSettings?.duoAgentPlatformServiceUrl ?? '';
    },
    selfHostedDuoAgentPlatformServiceSecureEnabled() {
      return this.duoSettings?.selfHostedDuoAgentPlatformServiceSecure ?? false;
    },
    disableConfigCheckboxes() {
      return this.availability === AVAILABILITY_OPTIONS.NEVER_ON;
    },
    shouldShowManagedModelAlert() {
      if (!this.showGitlabManagedModelAlert) return false;

      const isDuoOff = this.availability === AVAILABILITY_OPTIONS.NEVER_ON;
      if (isDuoOff) return false;

      const aiGatewayInputUpdated =
        this.aiGatewayUrl.trim() === '' && this.aiGatewayUrlInput.trim() !== '';
      const duoAgentPlatformServiceUrlUpdated =
        this.duoAgentPlatformServiceUrl.trim() === '' &&
        this.duoAgentPlatformServiceUrlInput.trim() !== '';

      return aiGatewayInputUpdated || duoAgentPlatformServiceUrlUpdated;
    },
    hasFormChanged() {
      return (
        this.disabledConnection !== this.disabledDirectConnectionMethod ||
        this.hasAiModelsFormChanged ||
        this.haveAiSettingsChanged ||
        this.hasExpandedAiLoggingChanged ||
        this.hasAuditEventStreamingChanged ||
        this.hasTokenUsageTrackingChanged ||
        this.chatExpirationDays !== this.duoChatExpirationDays ||
        this.chatExpirationColumn !== this.duoChatExpirationColumn ||
        this.hasDuoWorkflowFileAttachmentsEnabledChanged
      );
    },
    showDuoWorkflowFileAttachmentsSetting() {
      return Boolean(this.glFeatures.dapWebChatFileAttachments);
    },
    hasDuoWorkflowFileAttachmentsEnabledChanged() {
      return (
        this.duoWorkflowFileAttachmentsEnabled !== this.initialDuoWorkflowFileAttachmentsEnabled
      );
    },
    hasAiModelsFormChanged() {
      return this.aiModelsEnabled !== this.betaSelfHostedModelsEnabled;
    },
    haveAiSettingsChanged() {
      return (
        this.aiGatewayUrlInput !== this.aiGatewayUrl ||
        this.duoAgentPlatformServiceUrlInput !== this.duoAgentPlatformServiceUrl ||
        this.selfHostedDuoAgentPlatformServiceSecureInput !==
          this.selfHostedDuoAgentPlatformServiceSecureEnabled ||
        this.areDuoCoreFeaturesEnabled !== this.duoCoreFeaturesEnabled ||
        this.isDuoCliEnabled !== this.initialDuoCliEnabled ||
        this.aiGatewayTimeoutSecondsInput !== this.aiGatewayTimeoutSeconds ||
        this.hasMinimumAccessLevelExecuteAsyncChanged ||
        this.hasMinimumAccessLevelExecuteSyncChanged ||
        this.includeRecommendedAllowedDomainsInput !== this.includeRecommendedAllowedDomains ||
        this.allowAllUnixSocketsInput !== this.allowAllUnixSockets ||
        this.allowProjectExtensionInput !== this.allowProjectExtension ||
        this.hasRequireSandboxChanged ||
        this.hasWebSearchEnabledChanged ||
        this.autoModelRoutingEnabled !== undefined
      );
    },
    hasExpandedAiLoggingChanged() {
      return this.expandedLogging !== this.enabledExpandedLogging;
    },
    hasAuditEventStreamingChanged() {
      return this.auditEventStreamingEnabled !== this.aiAuditEventsStreamingEnabled;
    },
    hasTokenUsageTrackingChanged() {
      return this.tokenUsageTrackingEnabled !== this.duoTokenUsageTrackingEnabled;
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
    showWebSearchSetting() {
      return Boolean(this.glFeatures.dapWebSearch);
    },
    hasWebSearchEnabledChanged() {
      return (
        this.showWebSearchSetting && this.webSearchEnabledInput !== this.initialWebSearchEnabled
      );
    },
  },
  apollo: {
    duoSettings: {
      query: getDuoSettingsQuery,
      result({ data }) {
        if (!data?.duoSettings) return;

        const {
          aiGatewayUrl,
          aiGatewayTimeoutSeconds,
          duoAgentPlatformServiceUrl,
          selfHostedDuoAgentPlatformServiceSecure,
        } = data.duoSettings;

        this.aiGatewayUrlInput = aiGatewayUrl ?? '';
        this.aiGatewayTimeoutSecondsInput =
          aiGatewayTimeoutSeconds ?? AI_GATEWAY_TIMEOUT_SECONDS_DEFAULT;
        this.duoAgentPlatformServiceUrlInput = duoAgentPlatformServiceUrl ?? '';
        this.selfHostedDuoAgentPlatformServiceSecureInput =
          selfHostedDuoAgentPlatformServiceSecure ?? false;
      },
      error(error) {
        createAlert({
          message: s__(
            'AiPowered|An error occurred while loading GitLab Duo settings. Please try again.',
          ),
          error,
          captureError: true,
        });
      },
    },
  },
  methods: {
    async updateSettings({
      duoAvailability,
      experimentFeaturesEnabled,
      duoCoreFeaturesEnabled,
      duoCliEnabled,
      promptCacheEnabled,
      duoRemoteFlowsAvailability,
      foundationalAgentsEnabled,
      duoFoundationalFlowsAvailability,
      duoCodeSuggestionsAvailability,
      duoScheduledTriggersAvailability,
      duoCustomAgentsAvailability,
      duoCustomFlowsAvailability,
      duoExternalAgentsAvailability,
      foundationalAgentsStatuses,
      selectedFoundationalFlowIds,
      duoWorkflowsDefaultImageRegistry,
      duoAgentPlatformEnabled,
      toolApprovalForSessionAvailability,
      duoAutoModeAvailability,
      autoModelRoutingEnabled,
      namespaceAccessRules,
      minimumAccessLevelExecuteAsync,
      minimumAccessLevelExecuteSync,
      duoTemplateProject,
    }) {
      try {
        this.isLoading = true;

        this.areDuoCoreFeaturesEnabled = duoCoreFeaturesEnabled;
        this.isDuoCliEnabled = duoCliEnabled;
        this.autoModelRoutingEnabled = autoModelRoutingEnabled;
        this.minimumAccessLevelExecuteAsync = minimumAccessLevelExecuteAsync;
        this.minimumAccessLevelExecuteSync = minimumAccessLevelExecuteSync;
        this.duoTemplateProject = duoTemplateProject;

        if (this.haveAiSettingsChanged) {
          await this.updateAiSettings();
        }

        const transformedFoundationalAgentsStatuses = foundationalAgentsStatuses
          ?.filter((agent) => agent.enabled !== null)
          .map((agent) => ({
            reference: agent.reference,
            enabled: agent.enabled,
          }));

        await updateApplicationSettings({
          duo_availability: duoAvailability,
          instance_level_ai_beta_features_enabled: experimentFeaturesEnabled,
          model_prompt_cache_enabled: promptCacheEnabled,
          duo_remote_flows_availability: duoRemoteFlowsAvailability,
          duo_foundational_flows_availability: duoFoundationalFlowsAvailability,
          duo_code_suggestions_availability: duoCodeSuggestionsAvailability,
          duo_scheduled_automations_availability: duoScheduledTriggersAvailability,
          duo_custom_agents_availability: duoCustomAgentsAvailability,
          duo_custom_flows_availability: duoCustomFlowsAvailability,
          duo_external_agents_availability: duoExternalAgentsAvailability,
          duo_workflows_default_image_registry: duoWorkflowsDefaultImageRegistry,
          enabled_foundational_flows: selectedFoundationalFlowIds,
          disabled_direct_code_suggestions: this.disabledConnection,
          enabled_expanded_logging: this.expandedLogging,
          duo_token_usage_tracking_enabled: this.tokenUsageTrackingEnabled,
          duo_chat_expiration_days: this.chatExpirationDays,
          duo_chat_expiration_column: this.chatExpirationColumn,
          duo_agent_platform_enabled: duoAgentPlatformEnabled,
          tool_approval_for_session_availability: toolApprovalForSessionAvailability,
          duo_auto_mode_availability: duoAutoModeAvailability,
          foundational_agents_default_enabled: foundationalAgentsEnabled,
          duo_template_project_id: this.duoTemplateProject?.id ?? null,
          ...this.namespaceAccessRulesPayload(namespaceAccessRules),
          // Omitted when AI Governance owns the setting, so this form cannot overwrite it.
          ...(this.showAiAuditEventsStreamingSetting && {
            ai_audit_events_streaming_enabled: this.auditEventStreamingEnabled,
          }),
          ...(this.hasDuoWorkflowFileAttachmentsEnabledChanged && {
            duo_workflow_file_attachments_enabled: this.duoWorkflowFileAttachmentsEnabled,
          }),
          ...(foundationalAgentsStatuses && {
            foundational_agents_statuses: transformedFoundationalAgentsStatuses,
          }),
        });

        if (this.hasAiModelsFormChanged) {
          await this.updateAiModelsSetting();
        }

        visitUrlWithAlerts(this.redirectPath, [
          {
            message: __('Application settings saved successfully.'),
            variant: VARIANT_INFO,
          },
        ]);
      } catch (error) {
        this.onError(error);
      } finally {
        this.isLoading = false;
      }
    },
    async updateAiModelsSetting() {
      await axios
        .post(this.toggleBetaModelsPath)
        .catch((error) => {
          this.onError(error);
        })
        .finally(() => {
          this.isLoading = false;
        });
    },
    async updateAiSettings() {
      const input = {
        duoCoreFeaturesEnabled: this.areDuoCoreFeaturesEnabled,
        duoCliEnabled: this.isDuoCliEnabled,
      };

      if (this.hasIncludeRecommendedAllowedChanged) {
        input.includeRecommendedAllowed = this.includeRecommendedAllowedDomainsInput;
      }
      if (this.hasAllowAllUnixSocketsChanged) {
        input.allowAllUnixSockets = this.allowAllUnixSocketsInput;
      }
      if (this.hasAllowProjectExtensionChanged) {
        input.allowProjectExtension = this.allowProjectExtensionInput;
      }
      if (this.hasRequireSandboxChanged) {
        input.requireSandbox = this.requireSandboxInput;
      }
      if (this.hasWebSearchEnabledChanged) {
        input.webSearchEnabled = this.webSearchEnabledInput;
      }
      // Saved before Feature preview, so an explicit value is kept by the default-on rule.
      if (this.autoModelRoutingEnabled !== undefined) {
        input.autoModelRoutingEnabled = this.autoModelRoutingEnabled;
      }

      if (this.hasMinimumAccessLevelExecuteAsyncChanged) {
        input.minimumAccessLevelExecuteAsync =
          ACCESS_LEVELS_WITH_EVERYONE_AND_ADMIN[this.minimumAccessLevelExecuteAsync];
      }
      if (this.hasMinimumAccessLevelExecuteSyncChanged) {
        input.minimumAccessLevelExecute =
          ACCESS_LEVELS_WITH_EVERYONE_AND_ADMIN[this.minimumAccessLevelExecuteSync];
      }

      if (this.canUpdateSelfHostedModelSettings) {
        input.aiGatewayUrl = this.aiGatewayUrlInput;
        input.duoAgentPlatformServiceUrl = this.duoAgentPlatformServiceUrlInput;
        input.selfHostedDuoAgentPlatformServiceSecure =
          this.selfHostedDuoAgentPlatformServiceSecureInput;
      }

      if (this.canManageAigwTimeout) {
        input.aiGatewayTimeoutSeconds = this.aiGatewayTimeoutSecondsInput;
      }

      const { data } = await this.$apollo.mutate({
        mutation: updateAiSettingsMutation,
        variables: { input },
      });

      if (data) {
        const { errors } = data.duoSettingsUpdate;

        if (errors.length > 0) {
          throw new Error(errors[0]);
        }
      }
    },
    onConnectionFormChange(value) {
      this.disabledConnection = value;
    },
    onAiModelsFormChange(value) {
      this.aiModelsEnabled = value;
    },
    onAiGatewayUrlChange(value) {
      this.aiGatewayUrlInput = value;
    },
    onDuoAgentPlatformServiceUrlChange(value) {
      this.duoAgentPlatformServiceUrlInput = value;
    },
    onSelfHostedDuoAgentPlatformServiceSecureChange(value) {
      this.selfHostedDuoAgentPlatformServiceSecureInput = value;
    },
    onAvailabilityChanged(value) {
      this.availability = value;
    },
    onExpandedLoggingChange(value) {
      this.expandedLogging = value;
    },
    onAuditEventStreamingChange(value) {
      this.auditEventStreamingEnabled = value;
    },
    onTokenUsageTrackingChange(value) {
      this.tokenUsageTrackingEnabled = value;
    },
    onDuoChatHistoryExpirationDaysChange(value) {
      this.chatExpirationDays = value;
    },
    onDuoChatHistoryExpirationColumnChange(value) {
      this.chatExpirationColumn = value;
    },
    onAiGatewayTimeoutChange(value) {
      this.aiGatewayTimeoutSecondsInput = value;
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
    onDuoWorkflowFileAttachmentsChanged(value) {
      this.duoWorkflowFileAttachmentsEnabled = value;
    },
    onWebSearchChanged(value) {
      this.webSearchEnabledInput = value;
    },
    namespaceAccessRulesPayload(rules) {
      if (rules === undefined || rules === null) return {};

      const formattedRules = rules.map((rule) => ({
        through_namespace: rule.throughNamespace ? { id: rule.throughNamespace.id } : null,
        features: rule.features,
      }));

      return { duo_namespace_access_rules: formattedRules };
    },
    onError(error) {
      createAlert({
        message:
          error?.message ||
          __('An error occurred while updating your settings. Reload the page to try again.'),
        captureError: true,
        error,
      });
    },
  },
};
</script>
<template>
  <ai-common-settings
    :has-parent-form-changed="hasFormChanged"
    @submit="updateSettings"
    @radio-changed="onAvailabilityChanged"
  >
    <template #ai-common-settings-data-privacy>
      <duo-expanded-logging-form
        v-if="canConfigureAiLogging"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onExpandedLoggingChange"
      />
      <duo-audit-event-streaming-form
        v-if="showAiAuditEventsStreamingSetting"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onAuditEventStreamingChange"
      />
      <duo-token-usage-tracking-form
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onTokenUsageTrackingChange"
      />
      <duo-chat-history-expiration-form
        @change-expiration-days="onDuoChatHistoryExpirationDaysChange"
        @change-expiration-column="onDuoChatHistoryExpirationColumnChange"
      />
      <duo-workflow-file-attachments-form
        v-if="showDuoWorkflowFileAttachmentsSetting"
        :duo-workflow-file-attachments-enabled="duoWorkflowFileAttachmentsEnabled"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onDuoWorkflowFileAttachmentsChanged"
      />
      <duo-web-search-form
        v-if="showWebSearchSetting"
        :web-search-enabled="webSearchEnabledInput"
        :disabled-checkbox="disableConfigCheckboxes"
        instance-level
        @change="onWebSearchChanged"
      />
      <execution-environment-sandbox-form
        :require-sandbox="requireSandboxInput"
        :disabled-checkbox="disableConfigCheckboxes"
        @change="onRequireSandboxChanged"
      />
      <network-access-settings
        :include-recommended-allowed-domains="includeRecommendedAllowedDomainsInput"
        :allow-all-unix-sockets="allowAllUnixSocketsInput"
        :allow-project-extension="allowProjectExtensionInput"
        :disabled-checkbox="disableConfigCheckboxes"
        @include-recommended-allowed-domains-changed="onIncludeRecommendedAllowedDomainsChanged"
        @allow-all-unix-sockets-changed="onAllowAllUnixSocketsChanged"
        @allow-project-extension-changed="onAllowProjectExtensionChanged"
      />
    </template>

    <template #ai-common-settings-hosting>
      <h2 class="gl-heading-3 gl-mb-2 gl-mt-6" data-testid="hosting-subsection-header">
        {{ s__('AiPowered|Hosting') }}
      </h2>
      <p class="gl-text-subtle" data-testid="hosting-subsection-description">
        {{ s__('AiPowered|Define how your GitLab instance communicates with AI infrastructure.') }}
      </p>

      <code-suggestions-connection-form v-if="duoProVisible" @change="onConnectionFormChange" />

      <ai-gateway-timeout-input-form
        v-if="canManageAigwTimeout"
        :value="aiGatewayTimeoutSecondsInput"
        @change="onAiGatewayTimeoutChange"
      />

      <template v-if="canUpdateSelfHostedModelSettings">
        <ai-models-form @change="onAiModelsFormChange" />
        <duo-agent-platform-security-form
          v-if="exposeDuoAgentPlatformServiceUrl"
          :value="selfHostedDuoAgentPlatformServiceSecureInput"
          @secure-change="onSelfHostedDuoAgentPlatformServiceSecureChange"
        />

        <h3 class="gl-heading-4 gl-mb-2 gl-mt-6" data-testid="service-endpoints-subsection-header">
          {{ s__('AiPowered|Service endpoints') }}
        </h3>
        <p class="gl-text-subtle">
          {{
            s__('AiPowered|Configure the URLs your GitLab instance uses to connect to AI services.')
          }}
        </p>
        <missing-self-hosted-models-alert
          v-if="shouldShowManagedModelAlert"
          :model-selection-path="duoInstanceModelSelectionPath"
        />
        <ai-gateway-url-input-form :value="aiGatewayUrlInput" @change="onAiGatewayUrlChange" />
        <duo-agent-platform-service-url-input-form
          v-if="exposeDuoAgentPlatformServiceUrl"
          :value="duoAgentPlatformServiceUrlInput"
          @change="onDuoAgentPlatformServiceUrlChange"
        />
      </template>
    </template>
  </ai-common-settings>
</template>
