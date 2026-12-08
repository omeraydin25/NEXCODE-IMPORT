import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import createApolloClient from '~/lib/graphql';
import PersonalCreditsDashboardApp from './components/app.vue';

/**
 * @param {HTMLElement} el
 */
export function initPersonalCreditsDashboard(el) {
  if (!el) return null;

  const { groupsWithGitlabCredits } = el.dataset;

  Vue.use(VueApollo);
  const apolloProvider = new VueApollo({
    defaultClient: createApolloClient(),
  });

  return initVueApp({
    el,
    apolloProvider,
    name: 'PersonalCreditsDashboardRoot',
    provide: {
      groups: JSON.parse(groupsWithGitlabCredits),
    },
    component: PersonalCreditsDashboardApp,
  });
}
