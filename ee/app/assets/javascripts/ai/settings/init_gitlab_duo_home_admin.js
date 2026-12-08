import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import apolloProvider from 'ee/usage_quotas/shared/provider';
import GitlabDuoHome from 'ee/ai/settings/pages/gitlab_duo_home.vue';

export function initGitLabDuoHomeAdmin() {
  const el = document.getElementById('js-gitlab-duo-admin-page');

  if (!el) {
    return null;
  }

  const {
    agenticChatVerificationCheckEnabled,
    addDuoProSeatsUrl,
    exposeDuoAgentPlatformServiceUrl,
    duoSeatUtilizationPath,
    enabledExpandedLogging,
    isBulkAddOnAssignmentEnabled,
    subscriptionName,
    duoConfigurationPath,
    duoInstanceModelSelectionPath,
    duoAvailability,
    areDuoCoreFeaturesEnabled,
    directCodeSuggestionsEnabled,
    experimentFeaturesEnabled,
    promptCacheEnabled,
    betaSelfHostedModelsEnabled,
    areExperimentSettingsAllowed,
    arePromptCacheSettingsAllowed,
    duoAddOnStartDate,
    duoAddOnEndDate,
    amazonQReady,
    amazonQAutoReviewEnabled,
    amazonQConfigurationPath,
    canReadSelfHostedModels,
    canReadModelSelection,
    duoRemoteFlowsAvailability,
    duoFoundationalFlowsAvailability,
    isSaas,
    showSmPurchaseButton,
    isSmTrial,
    redirectPath,
    gitlabCreditsDashboardPath,
    selfManagedPurchaseCreditsPath,
  } = el.dataset;

  return initVueApp({
    el,
    name: 'GitlabDuoHome',
    apolloProvider,
    provide: {
      agenticChatVerificationCheckEnabled: parseBoolean(agenticChatVerificationCheckEnabled),
      exposeDuoAgentPlatformServiceUrl: parseBoolean(exposeDuoAgentPlatformServiceUrl),
      isSaaS: parseBoolean(isSaas),
      isAdminInstanceDuoHome: true,
      showSmPurchaseButton: parseBoolean(showSmPurchaseButton),
      isSmTrial: parseBoolean(isSmTrial),
      selfManagedPurchaseCreditsPath,
      addDuoProHref: addDuoProSeatsUrl,
      duoSeatUtilizationPath,
      isBulkAddOnAssignmentEnabled: parseBoolean(isBulkAddOnAssignmentEnabled),
      subscriptionName,
      duoConfigurationPath,
      duoInstanceModelSelectionPath,
      duoAvailability,
      areDuoCoreFeaturesEnabled: parseBoolean(areDuoCoreFeaturesEnabled),
      directCodeSuggestionsEnabled: parseBoolean(directCodeSuggestionsEnabled),
      expandedLoggingEnabled: parseBoolean(enabledExpandedLogging),
      experimentFeaturesEnabled: parseBoolean(experimentFeaturesEnabled),
      promptCacheEnabled: parseBoolean(promptCacheEnabled),
      betaSelfHostedModelsEnabled: parseBoolean(betaSelfHostedModelsEnabled),
      areExperimentSettingsAllowed: parseBoolean(areExperimentSettingsAllowed),
      arePromptCacheSettingsAllowed: parseBoolean(arePromptCacheSettingsAllowed),
      duoAddOnStartDate,
      duoAddOnEndDate,
      amazonQReady: parseBoolean(amazonQReady),
      amazonQAutoReviewEnabled: parseBoolean(amazonQAutoReviewEnabled),
      amazonQConfigurationPath,
      canReadSelfHostedModels: parseBoolean(canReadSelfHostedModels),
      canReadModelSelection: parseBoolean(canReadModelSelection),
      initialDuoRemoteFlowsAvailability: parseBoolean(duoRemoteFlowsAvailability),
      initialDuoFoundationalFlowsAvailability: parseBoolean(duoFoundationalFlowsAvailability),
      redirectPath,
      gitlabCreditsDashboardPath,
    },
    component: GitlabDuoHome,
  });
}
