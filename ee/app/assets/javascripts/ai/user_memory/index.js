import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createDefaultClient from '~/lib/graphql';
import UserMemoryApp from './components/user_memory_app.vue';

Vue.use(VueApollo);

export const initUserMemoryApp = (el = document.getElementById('js-user-memory-app')) => {
  if (!el) return null;

  const { defaultGroupId, maxLength, organizationId, showGroupSelector } = el.dataset;

  return initVueApp({
    el,
    name: 'UserMemoryRoot',
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient() }),
    component: UserMemoryApp,
    props: {
      defaultGroupId: defaultGroupId || null,
      maxLength: parseInt(maxLength, 10),
      organizationId: organizationId || null,
      showGroupSelector: parseBoolean(showGroupSelector),
    },
  });
};
