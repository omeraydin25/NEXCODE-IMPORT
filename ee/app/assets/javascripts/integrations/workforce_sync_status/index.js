import { parseBoolean } from '@gitlab/frontend-utils';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import SyncStatus from './components/sync_status.vue';

export const initWorkforceSyncStatus = () => {
  const el = document.getElementById('js-workforce-sync-status');

  if (!el) {
    return null;
  }

  const { groupFullPath, canSync } = el.dataset;

  Vue.use(VueApollo);

  return new Vue({
    el,
    name: 'WorkforceSyncStatusRoot',
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    provide: { groupFullPath, canSync: parseBoolean(canSync) },
    render(createElement) {
      return createElement(SyncStatus);
    },
  });
};
