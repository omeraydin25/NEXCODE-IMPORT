import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import WebAuthnRegistration from './components/registration.vue';
import PasskeyRegistration from './components/passkey_registration.vue';

export const initWebAuthnRegistration = () => {
  const el = document.getElementById('js-device-registration');

  if (!el) {
    return null;
  }

  const { initialError, passwordRequired, targetPath } = el.dataset;

  return initVueApp({
    el,
    name: 'WebAuthnRegistrationRoot',
    provide: { initialError, passwordRequired: parseBoolean(passwordRequired), targetPath },
    component: WebAuthnRegistration,
  });
};

export const initPasskeyRegistration = () => {
  const el = document.getElementById('js-passkey-registration');

  if (!el) {
    return null;
  }

  const { initialError, passwordRequired, targetPath, twoFactorAuthPath } = el.dataset;

  return initVueApp({
    el,
    name: 'PasskeyRegistrationRoot',
    provide: {
      initialError,
      passwordRequired: parseBoolean(passwordRequired),
      path: targetPath,
      twoFactorAuthPath,
    },
    component: PasskeyRegistration,
  });
};
