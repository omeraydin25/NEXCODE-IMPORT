import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import createDefaultClient from '~/lib/graphql';
import { ACCESS_LEVEL_EVERYONE_INTEGER, AVAILABILITY_OPTIONS } from './constants';

Vue.use(VueApollo);

const apolloProvider = new VueApollo({
  defaultClient: createDefaultClient(),
});

const sanitizedInt = (value) => parseInt(value, 10) || ACCESS_LEVEL_EVERYONE_INTEGER;

const parseOptionalJson = (value) => {
  if (!value) return null;

  try {
    return convertObjectPropsToCamelCase(JSON.parse(value), { deep: true });
  } catch {
    return null;
  }
};

export const initAiSettings = (id, component, options = {}) => {
  const el = document.getElementById(id);

  if (!el) {
    return false;
  }

  const {
    exposeDuoAgentPlatformServiceUrl,
    canUpdateSelfHostedModelSettings,
    canManageAigwTimeout,
    canConfigureAiLogging,
    duoAvailabilityCascadingSettings,
    duoRemoteFlowsCascadingSettings,
    duoFoundationalFlowsCascadingSettings,
    duoCodeSuggestionsCascadingSettings,
    duoScheduledTriggersCascadingSettings,
    duoCustomAgentsCascadingSettings,
    duoCustomFlowsCascadingSettings,
    duoExternalAgentsCascadingSettings,
    toolApprovalForSessionCascadingSettings,
    toolApprovalForSessionAvailability,
    duoAutoModeCascadingSettings,
    duoAutoModeAvailability,
    duoAvailability,
    areDuoSettingsLocked,
    duoAvailabilityAdminLocked,
    experimentFeaturesEnabled,
    duoCoreFeaturesEnabled,
    duoRemoteFlowsAvailability,
    duoFoundationalFlowsAvailability,
    duoCodeSuggestionsAvailability,
    duoScheduledTriggersAvailability,
    duoCustomAgentsAvailability,
    duoCustomFlowsAvailability,
    duoExternalAgentsAvailability,
    duoWorkflowsDefaultImageRegistry,
    promptCacheEnabled,
    redirectPath,
    updateId,
    duoProVisible,
    disabledDirectConnectionMethod,
    codeCompletionsSelfHosted,
    showEarlyAccessBanner,
    earlyAccessPath,
    betaSelfHostedModelsEnabled,
    toggleBetaModelsPath,
    amazonQAvailable,
    amazonQAutoReviewEnabled,
    onGeneralSettingsPage,
    areExperimentSettingsAllowed,
    arePromptCacheSettingsAllowed,
    enabledExpandedLogging,
    aiAuditEventsStreamingEnabled,
    showAiAuditEventsStreamingSetting,
    duoTokenUsageTrackingEnabled,
    duoChatExpirationDays,
    duoChatExpirationColumn,
    duoWorkflowMcpEnabled,
    duoWorkflowMcpAvailable,
    aiUsageDataCollectionAvailable,
    aiUsageDataCollectionEnabled,
    aiCatalogRestrictedToGroupHierarchy,
    aiCatalogRestrictedToGroupHierarchyAvailable,
    aiAuditEventsStorageEnabled,
    aiAuditEventsStorageCascadingSettings,
    duoWorkflowAvailable,
    promptInjectionProtectionLevel,
    promptInjectionProtectionAvailable,
    webSearchEnabled,
    webSearchAvailable,
    duoWorkflowFileAttachmentsEnabled,
    duoWorkflowFileAttachmentsAvailable,
    isSaas,
    canReadNamespaceDuoAvailability,
    foundationalAgentsDefaultEnabled,
    showFoundationalAgentsAvailability,
    showFoundationalAgentsPerAgentAvailability,
    showDuoAgentPlatformEnablementSetting,
    foundationalAgentsStatuses,
    availableFoundationalFlows,
    selectedFoundationalFlowReferences,
    duoEnterpriseActive,
    codeReviewFlowConsentGiven,
    duoAgentPlatformEnabled,
    duoCliEnabled,
    namespaceAccessRules,
    aiMinimumAccessLevelToExecute,
    aiMinimumAccessLevelToExecuteAsync,
    duoTemplateProject,
    showDuoTemplateProject,
    templateProjectGroupId,
    groupFullPath,
    includeRecommendedAllowed,
    allowAllUnixSockets,
    allowProjectExtension,
    requireSandbox,
    requireSandboxAvailable,
    duoInstanceModelSelectionPath,
    showGitlabManagedModelAlert,
    duoAgentPlatformOwnerEnabled,
    foundationalAgentsOwnerEnabled,
    rootAncestorName,
    rootAncestorCascadingSettings,
    groupMcpServersPath,
    duoWorkflowMcpRootEnabled,
    mcpServersAvailable,
    groupIsRoot,
    duoOrbit,
    readinessCardEnabled,
    autoModelRoutingEnabled,
  } = el.dataset;

  const namespaceAccessRulesParsed = parseOptionalJson(namespaceAccessRules);
  const duoAvailabilityCascadingSettingsParsed = parseOptionalJson(
    duoAvailabilityCascadingSettings,
  );
  const duoRemoteFlowsCascadingSettingsParsed = parseOptionalJson(duoRemoteFlowsCascadingSettings);
  const duoFoundationalFlowsCascadingSettingsParsed = parseOptionalJson(
    duoFoundationalFlowsCascadingSettings,
  );
  const duoCodeSuggestionsCascadingSettingsParsed = parseOptionalJson(
    duoCodeSuggestionsCascadingSettings,
  );
  const duoScheduledTriggersCascadingSettingsParsed = parseOptionalJson(
    duoScheduledTriggersCascadingSettings,
  );
  const duoCustomAgentsCascadingSettingsParsed = parseOptionalJson(
    duoCustomAgentsCascadingSettings,
  );
  const duoCustomFlowsCascadingSettingsParsed = parseOptionalJson(duoCustomFlowsCascadingSettings);
  const duoExternalAgentsCascadingSettingsParsed = parseOptionalJson(
    duoExternalAgentsCascadingSettings,
  );
  const toolApprovalForSessionCascadingSettingsParsed = parseOptionalJson(
    toolApprovalForSessionCascadingSettings,
  );
  const duoAutoModeCascadingSettingsParsed = parseOptionalJson(duoAutoModeCascadingSettings);
  const aiAuditEventsStorageCascadingSettingsParsed = parseOptionalJson(
    aiAuditEventsStorageCascadingSettings,
  );

  const parsedFoundationalAgentsStatuses = foundationalAgentsStatuses
    ? convertObjectPropsToCamelCase(JSON.parse(foundationalAgentsStatuses), {
        deep: true,
      }).map((agent) => ({
        ...agent,
        enabled: agent.enabled === null ? null : parseBoolean(agent.enabled),
      }))
    : [];

  return initVueApp({
    el,
    apolloProvider,
    provide: {
      exposeDuoAgentPlatformServiceUrl: parseBoolean(exposeDuoAgentPlatformServiceUrl),
      canUpdateSelfHostedModelSettings: parseBoolean(canUpdateSelfHostedModelSettings),
      canManageAigwTimeout: parseBoolean(canManageAigwTimeout),
      canConfigureAiLogging: parseBoolean(canConfigureAiLogging),
      duoAvailabilityCascadingSettings: duoAvailabilityCascadingSettingsParsed,
      duoRemoteFlowsCascadingSettings: duoRemoteFlowsCascadingSettingsParsed,
      duoFoundationalFlowsCascadingSettings: duoFoundationalFlowsCascadingSettingsParsed,
      duoCodeSuggestionsCascadingSettings: duoCodeSuggestionsCascadingSettingsParsed,
      duoScheduledTriggersCascadingSettings: duoScheduledTriggersCascadingSettingsParsed,
      duoCustomAgentsCascadingSettings: duoCustomAgentsCascadingSettingsParsed,
      duoCustomFlowsCascadingSettings: duoCustomFlowsCascadingSettingsParsed,
      duoExternalAgentsCascadingSettings: duoExternalAgentsCascadingSettingsParsed,
      toolApprovalForSessionCascadingSettings:
        toolApprovalForSessionCascadingSettingsParsed || null,
      duoAutoModeCascadingSettings: duoAutoModeCascadingSettingsParsed || null,
      areDuoSettingsLocked: parseBoolean(areDuoSettingsLocked),
      duoAvailabilityAdminLocked: parseBoolean(duoAvailabilityAdminLocked),
      duoAvailability,
      experimentFeaturesEnabled: parseBoolean(experimentFeaturesEnabled),
      duoCoreFeaturesEnabled: parseBoolean(duoCoreFeaturesEnabled),
      promptCacheEnabled: parseBoolean(promptCacheEnabled),
      disabledDirectConnectionMethod: parseBoolean(disabledDirectConnectionMethod),
      codeCompletionsSelfHosted: parseBoolean(codeCompletionsSelfHosted),
      showEarlyAccessBanner: parseBoolean(showEarlyAccessBanner),
      duoWorkflowMcpEnabled: parseBoolean(duoWorkflowMcpEnabled),
      duoWorkflowMcpAvailable: parseBoolean(duoWorkflowMcpAvailable),
      duoWorkflowAvailable: parseBoolean(duoWorkflowAvailable),
      promptInjectionProtectionLevel,
      promptInjectionProtectionAvailable: parseBoolean(promptInjectionProtectionAvailable),
      initialWebSearchEnabled: parseBoolean(webSearchEnabled),
      webSearchAvailable: parseBoolean(webSearchAvailable),
      initialDuoWorkflowFileAttachmentsEnabled: parseBoolean(duoWorkflowFileAttachmentsEnabled),
      duoWorkflowFileAttachmentsAvailable: parseBoolean(duoWorkflowFileAttachmentsAvailable),
      betaSelfHostedModelsEnabled: parseBoolean(betaSelfHostedModelsEnabled),
      foundationalAgentsDefaultEnabled: parseBoolean(foundationalAgentsDefaultEnabled),
      showFoundationalAgentsAvailability: parseBoolean(showFoundationalAgentsAvailability),
      showFoundationalAgentsPerAgentAvailability: parseBoolean(
        showFoundationalAgentsPerAgentAvailability,
      ),
      showDuoAgentPlatformEnablementSetting: parseBoolean(showDuoAgentPlatformEnablementSetting),
      initialFoundationalAgentsStatuses: parsedFoundationalAgentsStatuses,
      initialDuoAgentPlatformEnabled: parseBoolean(duoAgentPlatformEnabled),
      initialDuoCliEnabled: parseBoolean(duoCliEnabled),
      toggleBetaModelsPath,
      enabledExpandedLogging: parseBoolean(enabledExpandedLogging),
      aiAuditEventsStreamingEnabled: parseBoolean(aiAuditEventsStreamingEnabled),
      showAiAuditEventsStreamingSetting: parseBoolean(showAiAuditEventsStreamingSetting),
      duoTokenUsageTrackingEnabled: parseBoolean(duoTokenUsageTrackingEnabled),
      earlyAccessPath,
      amazonQAvailable: parseBoolean(amazonQAvailable),
      amazonQAutoReviewEnabled: parseBoolean(amazonQAutoReviewEnabled),
      onGeneralSettingsPage: parseBoolean(onGeneralSettingsPage),
      areExperimentSettingsAllowed: parseBoolean(areExperimentSettingsAllowed),
      arePromptCacheSettingsAllowed: parseBoolean(arePromptCacheSettingsAllowed),
      duoChatExpirationDays: parseInt(duoChatExpirationDays, 10),
      duoChatExpirationColumn,
      aiUsageDataCollectionAvailable: parseBoolean(aiUsageDataCollectionAvailable),
      aiUsageDataCollectionEnabled: parseBoolean(aiUsageDataCollectionEnabled),
      aiCatalogRestrictedToGroupHierarchy: parseBoolean(aiCatalogRestrictedToGroupHierarchy),
      aiCatalogRestrictedToGroupHierarchyAvailable: parseBoolean(
        aiCatalogRestrictedToGroupHierarchyAvailable,
      ),
      aiAuditEventsStorageEnabled: parseBoolean(aiAuditEventsStorageEnabled),
      aiAuditEventsStorageCascadingSettings: aiAuditEventsStorageCascadingSettingsParsed,
      initialDuoRemoteFlowsAvailability: parseBoolean(duoRemoteFlowsAvailability),
      initialDuoFoundationalFlowsAvailability: parseBoolean(duoFoundationalFlowsAvailability),
      initialDuoCodeSuggestionsAvailability: parseBoolean(duoCodeSuggestionsAvailability),
      initialDuoScheduledTriggersAvailability: parseBoolean(duoScheduledTriggersAvailability),
      initialDuoCustomAgentsAvailability: parseBoolean(duoCustomAgentsAvailability),
      initialDuoCustomFlowsAvailability: parseBoolean(duoCustomFlowsAvailability),
      initialDuoExternalAgentsAvailability: parseBoolean(duoExternalAgentsAvailability),
      initialToolApprovalForSessionAvailability:
        toolApprovalForSessionAvailability || AVAILABILITY_OPTIONS.DEFAULT_OFF,
      initialDuoAutoModeAvailability: duoAutoModeAvailability || AVAILABILITY_OPTIONS.DEFAULT_OFF,
      initialDuoWorkflowsDefaultImageRegistry: duoWorkflowsDefaultImageRegistry || '',
      isSaaS: parseBoolean(isSaas),
      canReadNamespaceDuoAvailability: parseBoolean(canReadNamespaceDuoAvailability),
      isGroupSettings: options?.isGroupSettings || false,
      templateProjectGroupId,
      showDuoTemplateProject: parseBoolean(showDuoTemplateProject),
      duoEnterpriseActive: parseBoolean(duoEnterpriseActive),
      initialCodeReviewFlowConsentGiven: parseBoolean(codeReviewFlowConsentGiven),
      availableFoundationalFlows: (() => {
        const flows = availableFoundationalFlows ? JSON.parse(availableFoundationalFlows) : [];
        return flows;
      })(),
      initialSelectedFoundationalFlowIds: (() => {
        const selected = selectedFoundationalFlowReferences
          ? JSON.parse(selectedFoundationalFlowReferences)
          : [];
        return selected;
      })(),
      initialNamespaceAccessRules: namespaceAccessRulesParsed,
      groupFullPath: groupFullPath || null,
      initialMinimumAccessLevelExecuteSync: sanitizedInt(aiMinimumAccessLevelToExecute),
      initialMinimumAccessLevelExecuteAsync: sanitizedInt(aiMinimumAccessLevelToExecuteAsync),
      initialDuoTemplateProject: duoTemplateProject
        ? convertObjectPropsToCamelCase(JSON.parse(duoTemplateProject), { deep: true })
        : null,
      includeRecommendedAllowedDomains: parseBoolean(includeRecommendedAllowed),
      allowAllUnixSockets: parseBoolean(allowAllUnixSockets),
      allowProjectExtension: parseBoolean(allowProjectExtension),
      requireSandbox: parseBoolean(requireSandbox),
      requireSandboxAvailable: parseBoolean(requireSandboxAvailable),
      duoInstanceModelSelectionPath,
      showGitlabManagedModelAlert: parseBoolean(showGitlabManagedModelAlert),
      duoAgentPlatformOwnerEnabled: parseBoolean(duoAgentPlatformOwnerEnabled),
      foundationalAgentsOwnerEnabled: parseBoolean(foundationalAgentsOwnerEnabled),
      rootAncestorName: rootAncestorName || '',
      rootAncestorCascadingSettings: parseOptionalJson(rootAncestorCascadingSettings),
      groupMcpServersPath: groupMcpServersPath || null,
      duoWorkflowMcpRootEnabled: parseBoolean(duoWorkflowMcpRootEnabled),
      mcpServersAvailable: parseBoolean(mcpServersAvailable),
      groupIsRoot: parseBoolean(groupIsRoot),
      duoOrbit: parseOptionalJson(duoOrbit) || {},
      readinessCardEnabled: parseBoolean(readinessCardEnabled),
      // Missing or empty (the backend renders nil as '') means never set, which differs from false.
      initialAutoModelRoutingEnabled: autoModelRoutingEnabled
        ? parseBoolean(autoModelRoutingEnabled)
        : null,
    },
    component,
    props: {
      redirectPath,
      updateId,
      duoProVisible: parseBoolean(duoProVisible),
    },
  });
};
