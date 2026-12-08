import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { defaultClient } from '~/graphql_shared/issuable_client';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import ResolveWithDuoButton from 'ee/merge_conflicts/components/resolve_with_duo_button.vue';

Vue.use(VueApollo);

const apolloProvider = new VueApollo({
  defaultClient,
});

export function initResolveWithDuo() {
  const el = document.querySelector('.js-resolve-with-duo');

  if (!el) return;

  const mr = { ...el.dataset };

  initVueApp({
    el,
    name: 'ResolveWithDuoButtonApp',
    apolloProvider,
    component: ResolveWithDuoButton,
    props: { mr },
    attrs: { class: 'gl-hidden @sm/panel:gl-inline-flex gl-self-start' },
  });
}
