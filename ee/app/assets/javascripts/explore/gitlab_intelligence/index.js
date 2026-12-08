import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { initVueApp, unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import GitlabIntelligenceApp from './components/app.vue';
import { initHostIntegration } from './host';

const teardowns = new WeakMap();

// `createDefaultClient` registers every client it builds for the life of the page, so the
// app builds its own client once and reuses it on every mount.
let ownApolloClient;
const getOwnApolloClient = () => {
  if (!ownApolloClient) ownApolloClient = createDefaultClient();

  return ownApolloClient;
};

// The counterpart of `mountGitlabIntelligence`, as an MFE's `unmount(el)` is of its `mount`.
export const unmountGitlabIntelligence = (el) => {
  const teardown = teardowns.get(el);
  teardowns.delete(el);
  teardown?.();
};

// Mounts the app inside `el`, as an MFE host mounts a remote with `mount(el, context)`.
// Pass `apolloClient` to use the host's client; without one the app builds its own.
export const mountGitlabIntelligence = (el, { apolloClient } = {}) => {
  // A second app on the element would leave the first one's listeners behind.
  unmountGitlabIntelligence(el);

  const { basePath } = el.dataset;

  // `initVueApp` replaces the element it mounts on. Mounting on a child keeps `el` in the
  // page, so the app can mount on it again.
  const root = document.createElement('div');
  el.appendChild(root);

  // Not an `initVueApp` plugin: the Vue 3 shim wires `$apollo` only once this has run, and
  // `initVueApp` installs the provider before its plugins.
  Vue.use(VueApollo);

  const host = initHostIntegration(basePath);
  const defaultClient = apolloClient ?? getOwnApolloClient();

  const app = initVueApp({
    el: root,
    name: 'GitlabIntelligenceRoot',
    apolloProvider: new VueApollo({ defaultClient }),
    router: host.router,
    component: GitlabIntelligenceApp,
  });

  teardowns.set(el, () => {
    unmountVueApp(app);
    host.destroy();
  });

  return app;
};

export const initGitlabIntelligence = (options) => {
  const el = document.getElementById('js-explore-gitlab-intelligence');

  if (!el) {
    return false;
  }

  return mountGitlabIntelligence(el, options);
};
