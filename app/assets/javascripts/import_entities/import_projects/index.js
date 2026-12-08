import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import Translate from '~/vue_shared/translate';
import createDefaultClient from '~/lib/graphql';
import { pinia } from '~/pinia/instance';
import ImportProjectsTable from './components/import_projects_table.vue';

import { useImportProjects } from './store';

Vue.use(Translate);
Vue.use(VueApollo);

export function initStoreFromElement(element) {
  const {
    ciCdOnly,
    canSelectNamespace,
    provider,

    reposPath,
    jobsPath,
    importPath,
    cancelPath,
    defaultTargetNamespace,
  } = element.dataset;

  const store = useImportProjects();
  store.setInitialState({
    defaultTargetNamespace,
    ciCdOnly: parseBoolean(ciCdOnly),
    canSelectNamespace: parseBoolean(canSelectNamespace),
    provider,
    endpoints: {
      reposPath,
      jobsPath,
      importPath,
      cancelPath,
    },
  });
}

export function initPropsFromElement(element) {
  return {
    providerTitle: element.dataset.providerTitle,
    filterable: parseBoolean(element.dataset.filterable),
    paginatable: parseBoolean(element.dataset.paginatable),
    optionalStages: JSON.parse(element.dataset.optionalStages),
    cancelable: Boolean(element.dataset.cancelPath),
  };
}

const defaultClient = createDefaultClient();

const apolloProvider = new VueApollo({
  defaultClient,
});

export default function mountImportProjectsTable({
  mountElement,
  Component = ImportProjectsTable,
  extraProps = () => ({}),
  extraProvide = () => ({}),
}) {
  if (!mountElement) return undefined;

  initStoreFromElement(mountElement);
  const props = initPropsFromElement(mountElement);
  const { detailsPath, userNamespace } = mountElement.dataset;

  return new Vue({
    el: mountElement,
    name: 'ImportProjectsRoot',
    pinia,
    apolloProvider,
    provide: {
      detailsPath,
      userNamespace,
      ...extraProvide(mountElement.dataset),
    },
    render(createElement) {
      // We are using attrs instead of props so root-level component with inheritAttrs
      // will be able to pass them down
      return createElement(Component, { attrs: { ...props, ...extraProps(mountElement.dataset) } });
    },
  });
}
