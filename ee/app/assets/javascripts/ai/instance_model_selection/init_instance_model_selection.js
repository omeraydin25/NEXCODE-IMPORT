import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import createRouter from './router';

Vue.use(VueApollo);

const apolloProvider = new VueApollo({
  defaultClient: createDefaultClient(),
});

export function initInstanceModelSelection() {
  const el = document.getElementById('js-duo-instance-model-selection');

  if (!el) {
    return null;
  }

  const {
    basePath,
    instanceId,
    modelOptions,
    betaModelsEnabled,
    duoConfigurationSettingsPath,
    canReadModelSelection,
    canUpdateModelSelection,
    canReadSelfHostedModels,
    canCreateSelfHostedModels,
    canUpdateSelfHostedModels,
    canDeleteSelfHostedModels,
    canUpdateSelfHostedModelSettings,
    isDedicatedInstance,
    canManageDapSelfHostedModels,
    modelSelectionAllowlistAvailable,
    purchaseCreditsPath,
    autoRoutingEnabled,
  } = JSON.parse(el.dataset.viewModel);

  const router = createRouter(basePath);

  return new Vue({
    el,
    name: 'InstanceModelSelectionRootApp',
    apolloProvider,
    router,
    provide: {
      basePath,
      instanceId,
      modelOptions,
      betaModelsEnabled,
      duoConfigurationSettingsPath,
      canReadModelSelection,
      canUpdateModelSelection,
      canReadSelfHostedModels,
      canCreateSelfHostedModels,
      canUpdateSelfHostedModels,
      canDeleteSelfHostedModels,
      canUpdateSelfHostedModelSettings,
      isDedicatedInstance,
      canManageDapSelfHostedModels,
      modelSelectionAllowlistAvailable,
      purchaseCreditsPath,
      autoRoutingEnabled,
    },
    render(createElement) {
      return createElement('router-view');
    },
  });
}
