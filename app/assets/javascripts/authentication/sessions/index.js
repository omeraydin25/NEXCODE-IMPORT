import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { s__ } from '~/locale';
import PasskeyAuthentication from './components/passkey_authentication.vue';
import SessionExpireModal from './components/session_expire_modal.vue';
import { BROADCAST_CHANNEL_SESSION_EXPIRY } from './constants';

export const initPasskeyAuthentication = () => {
  const el = document.getElementById('js-passkey-authentication');

  if (!el) {
    return false;
  }

  const { path, rememberMe } = el.dataset;

  return initVueApp({
    el,
    name: 'PasskeyRoot',
    component: PasskeyAuthentication,
    props: {
      path,
      rememberMe,
      webauthnParams: JSON.parse(gon.webauthn.options),
    },
  });
};

export const initExpireSessionModal = () => {
  const el = document.getElementById('js-session-expire-modal');

  if (!el) return null;

  const { rememberMeExpiresAt, sessionTimeout, signInUrl } = el.dataset;
  const message = s__(
    'SessionExpire|Please, sign in again. To avoid data loss, if you have unsaved edits, dismiss the modal and copy the unsaved text before sign in again.',
  );
  const title = s__('SessionExpire|Your session has expired');
  return initVueApp({
    el,
    name: 'SessionExpireModalRoot',
    component: SessionExpireModal,
    props: {
      announceShown: true,
      broadcastChannel: BROADCAST_CHANNEL_SESSION_EXPIRY,
      message,
      rememberMeExpiresAt: rememberMeExpiresAt ? parseInt(rememberMeExpiresAt, 10) : null,
      sessionTimeout: parseInt(sessionTimeout, 10),
      signInUrl,
      title,
    },
  });
};
