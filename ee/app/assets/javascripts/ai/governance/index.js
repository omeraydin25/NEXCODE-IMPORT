import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import { cacheConfig } from './graphql/cache_config';
import GovernanceApp from './components/governance_app.vue';

Vue.use(VueApollo);

export const initGovernanceApp = () => {
  const el = document.querySelector('#js-governance');

  if (!el) {
    return false;
  }

  const {
    groupId,
    groupFullPath,
    projectId,
    projectFullPath,
    editable,
    aiAuditEventsStorageEnabled,
    aiAuditEventsSettingsPath,
    aiGovernanceEnabled,
    permittedTabs,
    clickHouseEnabled,
    canRevokeUserAccess,
    skillguardStatus,
  } = el.dataset;

  const apolloProvider = new VueApollo({
    defaultClient: createDefaultClient({}, { cacheConfig }),
  });

  return initVueApp({
    el,
    name: 'GovernanceRoot',
    apolloProvider,
    provide: {
      groupId,
      groupFullPath,
      projectId: projectId || null,
      projectFullPath: projectFullPath || '',
      aiToolRulesEditable: editable === undefined ? true : parseBoolean(editable),
      aiAuditEventsStorageEnabled:
        aiAuditEventsStorageEnabled === undefined
          ? true
          : parseBoolean(aiAuditEventsStorageEnabled),
      aiAuditEventsSettingsPath: aiAuditEventsSettingsPath || '',
      aiGovernanceEnabled:
        aiGovernanceEnabled === undefined ? true : parseBoolean(aiGovernanceEnabled),
      permittedTabs: permittedTabs ? JSON.parse(permittedTabs) : [],
      clickHouseEnabled: parseBoolean(clickHouseEnabled),
      canRevokeUserAccess: parseBoolean(canRevokeUserAccess),
      skillguardStatus: skillguardStatus
        ? convertObjectPropsToCamelCase(JSON.parse(skillguardStatus))
        : null,
      glFeatures: gon.features || {},
    },
    component: GovernanceApp,
  });
};
