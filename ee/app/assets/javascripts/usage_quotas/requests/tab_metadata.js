import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { s__ } from '~/locale';
import { createAsyncTabContentWrapper } from '~/usage_quotas/components/async_tab_content_wrapper';
import { mockResolvers } from './graphql/mock_resolvers';

export const getRequestsTabMetadata = () => {
  const el = document.querySelector('#js-requests-usage-app');

  if (!el) return false;

  const { fullPath } = el.dataset;

  const apolloProvider = new VueApollo({
    defaultClient: createDefaultClient(mockResolvers),
  });

  const RequestsUsageApp = () => {
    const component = import(
      /* webpackChunkName: 'uq_requests' */ './components/requests_usage_app.vue'
    );
    return createAsyncTabContentWrapper(component);
  };

  return {
    title: s__('UsageQuota|Requests'),
    hash: '#requests-usage-tab',
    testid: 'requests-tab',
    featureCategory: 'consumables_cost_management',
    component: {
      name: 'RequestsUsageTab',
      apolloProvider,
      provide: { fullPath },
      render(createElement) {
        return createElement(RequestsUsageApp);
      },
    },
  };
};
