import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import DashboardApp from './components/dashboard_v2_app.vue';

Vue.use(VueApollo);

const apolloProvider = new VueApollo({
  defaultClient: createDefaultClient(),
});

export default (el) => {
  if (!el) return null;

  const { fullPath, namespaceType, newPolicyPath, disableNewPolicy, packageRulesEnabled } =
    el.dataset;

  return initVueApp({
    el,
    name: 'DependencyFirewallDashboardRoot',
    apolloProvider,
    provide: { namespaceType },
    component: DashboardApp,
    props: {
      fullPath,
      namespaceType,
      newPolicyPath,
      disableNewPolicy: parseBoolean(disableNewPolicy),
      packageRulesEnabled: parseBoolean(packageRulesEnabled),
    },
  });
};
