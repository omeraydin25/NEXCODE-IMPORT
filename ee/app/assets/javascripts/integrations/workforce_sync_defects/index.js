import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import SyncDefects from './components/sync_defects.vue';

export const initWorkforceSyncDefects = () => {
  const el = document.getElementById('js-workforce-sync-defects');

  if (!el) {
    return null;
  }

  const { groupFullPath } = el.dataset;

  Vue.use(VueApollo);

  return initVueApp({
    el,
    name: 'WorkforceSyncDefectsRoot',
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    provide: { groupFullPath },
    component: SyncDefects,
  });
};
