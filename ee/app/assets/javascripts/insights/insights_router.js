import Vue from 'vue';
import VueRouter from 'vue-router';
import { useInsightsStore } from 'ee/insights/stores';
import { pinia } from '~/pinia/instance';
import Insights from './components/insights.vue';

Vue.use(VueRouter);

export default function createRouter() {
  const router = new VueRouter({
    mode: 'hash',
    routes: [
      {
        name: 'insights',
        path: '/:tabId',
        /**
         * Vue router 4 does not support declaring routes without
         * a defined component or children. Because we are
         * not using `<router-view>` in the Insights app, this
         * still has to be declared and will have no impact on the
         * app.
         */
        component: Insights,
      },
    ],
  });

  router.beforeEach((to, from, next) => {
    const page = to.path.substr(1);

    useInsightsStore(pinia).setActiveTab(page);

    next();
  });

  return router;
}
