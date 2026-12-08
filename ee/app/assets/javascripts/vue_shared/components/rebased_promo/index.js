import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createDefaultClient from '~/lib/graphql';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import RebasedPromo from './rebased_promo.vue';

Vue.use(VueApollo);

export const initRebasedPromo = () => {
  const el = document.getElementById('js-rebased-promo');

  if (!el) return false;

  return initVueApp({
    el,
    name: 'RebasedPromoRoot',
    apolloProvider: new VueApollo({
      defaultClient: createDefaultClient(),
    }),
    component: RebasedPromo,
    props: {
      placement: 'profile',
    },
  });
};
