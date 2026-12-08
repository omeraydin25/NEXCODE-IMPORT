import Vue from 'vue';
import VueRouter from 'vue-router';
import { createRoutes } from './router';

// The app's integration with the page it runs in. How an MFE host offers the URL is still
// open, so nothing else in the app touches it.

Vue.use(VueRouter);

// Vue Router keeps the path of a history entry in the entry's state, and rewrites the entry
// it leaves to that path. GlTabs and other code write an entry with an empty state, so after
// going back or forward onto one, the path is put back before the router needs it.
const restoreHistoryStatePath = (to, _from, failure) => {
  const { state } = window.history;

  if (failure || !state || state.current) return;

  window.history.replaceState({ ...state, current: to.fullPath }, '');
};

export const createRouter = (base) => {
  const router = new VueRouter({ mode: 'history', base, routes: createRoutes() });

  router.afterEach(restoreHistoryStatePath);

  return router;
};

export const initHostIntegration = (basePath) => {
  const router = createRouter(basePath);

  // Vue Router drops its history listeners only when the last app using it calls
  // `app.unmount()`. Destroying the history drops them however the apps were taken down.
  const destroy = () => router.history.destroy();

  return { router, destroy };
};
