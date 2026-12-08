import Vue from 'vue';
import VueRouter from 'vue-router';
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  AGENTS_PLATFORM_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';

Vue.use(VueRouter);

// The drawer shows the inbox and the selected session side by side, so no
// route owns a view: the route only carries the selection, off the page URL.
// Route names match the Duo panel router so the inbox rows' `$router.push`
// resolves unchanged.
export const createRouter = () => {
  const router = new VueRouter({
    mode: 'abstract',
    routes: [
      { name: AGENTS_PLATFORM_INDEX_ROUTE, path: '/', component: { render: () => null } },
      { name: AGENTS_PLATFORM_SHOW_ROUTE, path: '/:id(\\d+)', component: { render: () => null } },
    ],
  });

  router.push({ name: AGENTS_PLATFORM_INDEX_ROUTE });

  return router;
};
