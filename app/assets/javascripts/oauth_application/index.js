import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import OAuthSecret from './components/oauth_secret.vue';

export const initOAuthApplicationSecret = () => {
  const el = document.querySelector('#js-oauth-application-secret');

  if (!el) {
    return null;
  }

  const { initialSecret, renewPath } = el.dataset;

  return initVueApp({
    el,
    name: 'OAuthSecretRoot',
    provide: { initialSecret, renewPath },
    component: OAuthSecret,
  });
};
