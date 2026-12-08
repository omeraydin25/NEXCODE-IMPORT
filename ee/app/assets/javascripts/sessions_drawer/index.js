import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { pinia } from '~/pinia/instance';
import { cacheConfig } from 'ee/ai/graphql';
import SessionsDrawerApp from './components/sessions_drawer_app.vue';
import { createRouter } from './router';
import { useSessionsDrawer } from './stores/drawer';

Vue.use(VueApollo);

let sessionsDrawerApp;

export default () => {
  if (sessionsDrawerApp) {
    useSessionsDrawer().openDrawer();
    return;
  }

  const el = document.createElement('div');
  document.body.append(el);

  sessionsDrawerApp = initVueApp({
    el,
    name: 'SessionsDrawerAppRoot',
    pinia,
    router: createRouter(),
    // The Duo panel's cache config: the session page writes its title and
    // status through its typePolicies.
    apolloProvider: new VueApollo({ defaultClient: createDefaultClient({}, { cacheConfig }) }),
    component: SessionsDrawerApp,
  });
};
