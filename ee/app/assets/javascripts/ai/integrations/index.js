import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import IntegrationsApp from './components/integrations_app.vue';
import AnthropicComplianceKeyPage from './components/anthropic_compliance_key_page.vue';

Vue.use(VueApollo);

export const initAiIntegrationsApp = () => {
  const el = document.getElementById('js-ai-integrations');

  if (!el) return null;

  const { groupFullPath, auditEventsPath, keyPagePath, canManage } = el.dataset;

  return initVueApp({
    el,
    name: 'AiIntegrationsRoot',
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    component: IntegrationsApp,
    props: { groupFullPath, auditEventsPath, keyPagePath, canManage: parseBoolean(canManage) },
  });
};

export const initAnthropicComplianceKeyApp = () => {
  const el = document.getElementById('js-anthropic-compliance-key');

  if (!el) return null;

  const { groupFullPath, integrationsPath } = el.dataset;

  return initVueApp({
    el,
    name: 'AnthropicComplianceKeyRoot',
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    component: AnthropicComplianceKeyPage,
    props: { groupFullPath, integrationsPath },
  });
};
