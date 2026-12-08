import Vue from 'vue';
import VueRouter from 'vue-router';
import BaseTab from 'ee/on_demand_scans/components/tabs/base_tab.vue';

Vue.use(VueRouter);

export const createRouter = () =>
  new VueRouter({
    mode: 'hash',
    routes: [
      {
        path: '/:tabId',
        name: 'tab',
        component: BaseTab,
      },
    ],
  });
