import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import OrganizationBillingApp from './components/app.vue';

Vue.use(VueApollo);

export const initOrganizationBilling = () => {
  const el = document.getElementById('js-organization-billing');

  if (!el) return false;

  const { organizationGid, viewModel } = el.dataset;
  const { gitlabSubscription, upgradePlans } = convertObjectPropsToCamelCase(
    JSON.parse(viewModel),
    {
      deep: true,
    },
  );

  return initVueApp({
    el,
    name: 'OrganizationBillingRoot',
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    provide: { organizationGid, gitlabSubscription, upgradePlans },
    component: OrganizationBillingApp,
  });
};
