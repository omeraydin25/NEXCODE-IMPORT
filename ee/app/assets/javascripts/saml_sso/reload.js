import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import SamlReloadModal from './components/saml_reload_modal.vue';

export const initSamlReloadModal = () => {
  const el = document.getElementById('js-saml-reload');

  if (!el) return null;

  const { samlProviderId, samlSessionsUrl } = el.dataset;

  return initVueApp({
    el,
    name: 'SamlReloadRoot',
    component: SamlReloadModal,
    props: { samlProviderId: parseInt(samlProviderId, 10), samlSessionsUrl },
  });
};
