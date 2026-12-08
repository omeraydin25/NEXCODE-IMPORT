import Vue from 'vue';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { observable } from '~/lib/utils/observable';
import PerformancePlugin from '~/performance/vue_performance_plugin';
import Translate from '~/vue_shared/translate';
import RegistryBreadcrumb from '~/packages_and_registries/harbor_registry/components/harbor_registry_breadcrumb.vue';
import { injectVueAppBreadcrumbs } from '~/lib/utils/breadcrumbs';
import createRouter from './router';
import HarborRegistryExplorer from './pages/index.vue';

Vue.use(Translate);

Vue.use(PerformancePlugin, {
  components: [
    'RegistryListPage',
    'ListHeader',
    'ImageListRow',
    'RegistryDetailsPage',
    'DetailsHeader',
    'TagsList',
  ],
});

export default (id) => {
  const el = document.getElementById(id);

  if (!el) {
    return null;
  }

  const {
    endpoint,
    connectionError,
    invalidPathError,
    isGroupPage,
    noContainersImage,
    containersErrorImage,
    repositoryUrl,
    harborIntegrationProjectName,
    projectName,
  } = el.dataset;

  const breadCrumbState = observable('harbor_registry_breadcrumb', {
    name: '',
    href: '',
    updateName(value) {
      this.name = value;
    },
    updateHref(value) {
      this.href = value;
    },
  });

  const router = createRouter(endpoint, breadCrumbState);

  const attachMainComponent = () => {
    return initVueApp({
      el,
      name: 'HarborRegistryExplorerRoot',
      router,
      provide() {
        return {
          breadCrumbState,
          endpoint,
          connectionError: parseBoolean(connectionError),
          invalidPathError: parseBoolean(invalidPathError),
          isGroupPage: parseBoolean(isGroupPage),
          repositoryUrl,
          harborIntegrationProjectName,
          projectName,
          containersErrorImage,
          noContainersImage,
        };
      },
      component: HarborRegistryExplorer,
    });
  };

  return {
    attachBreadcrumb: () => injectVueAppBreadcrumbs(router, RegistryBreadcrumb),
    attachMainComponent,
  };
};
