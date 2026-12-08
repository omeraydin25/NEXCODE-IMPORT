import { s__ } from '~/locale';
import { createAsyncTabContentWrapper } from '~/usage_quotas/components/async_tab_content_wrapper';

export const parseProvideData = (element) => {
  return element.dataset.viewModel ? JSON.parse(element.dataset.viewModel) : {};
};

export const getObservabilityTabMetadata = ({ includeEl = false } = {}) => {
  const el = document.querySelector('#js-observability-usage-app');

  if (!el) return false;

  const ObservabilityUsageApp = () => {
    const component = import(
      /* webpackChunkName: 'uq_observability' */ './components/observability_usage_app.vue'
    );
    return createAsyncTabContentWrapper(component);
  };

  const observabilityTabMetadata = {
    title: s__('UsageQuota|Observability'),
    hash: '#observability-usage-quota-tab',
    testid: 'observability-tab',
    featureCategory: 'error_budgets',
    component: {
      name: 'ObservabilityUsageTab',
      provide: parseProvideData(el),
      render(createElement) {
        return createElement(ObservabilityUsageApp);
      },
    },
  };

  if (includeEl) {
    observabilityTabMetadata.component.el = el;
  }

  return observabilityTabMetadata;
};
