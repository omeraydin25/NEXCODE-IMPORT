import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { updateHistory, removeParams } from '~/lib/utils/url_utility';
import RecoveryCodes from './components/recovery_codes.vue';
import TwoFactorActionConfirm from './components/two_factor_action_confirm.vue';
import EmailOtpActionConfirm from './components/email_otp_action_confirm.vue';
import { SUCCESS_QUERY_PARAM } from './constants';

export const initRecoveryCodes = () => {
  const el = document.querySelector('.js-2fa-recovery-codes');

  if (!el) {
    return false;
  }

  const { codes, redirectPath } = el.dataset;

  return initVueApp({
    el,
    name: 'RecoveryCodesRoot',
    component: RecoveryCodes,
    props: {
      codes: JSON.parse(codes),
      redirectPath,
    },
  });
};

export const initClose2faSuccessMessage = () => {
  const closeButton = document.querySelector('.js-close-2fa-enabled-success-alert');

  if (!closeButton) {
    return;
  }

  closeButton.addEventListener(
    'click',
    () => {
      updateHistory({
        url: removeParams([SUCCESS_QUERY_PARAM]),
        title: document.title,
        replace: true,
      });
    },
    { once: true },
  );
};

export const initTwoFactorConfirm = () => {
  document.querySelectorAll('.js-two-factor-action-confirm').forEach((el) => {
    const {
      modalTitle,
      buttonText,
      icon,
      messages,
      method,
      passwordRequired,
      path,
      size,
      variant,
    } = el.dataset;

    initVueApp({
      el,
      name: 'TwoFactorActionConfirmRoot',
      component: TwoFactorActionConfirm,
      props: {
        modalTitle,
        buttonText,
        icon,
        messages: JSON.parse(messages),
        method,
        passwordRequired: parseBoolean(passwordRequired),
        path,
        size,
        variant,
      },
    });
  });
};

export const initEmailOtpConfirm = () => {
  const el = document.getElementById('js-email-otp-action-confirm');

  if (!el) {
    return false;
  }

  const { helpText, disabled, emailOtpRequired, path } = el.dataset;

  return initVueApp({
    el,
    name: 'EmailOtpActionConfirmRoot',
    component: EmailOtpActionConfirm,
    props: {
      helpText,
      disabled: parseBoolean(disabled),
      emailOtpRequired: parseBoolean(emailOtpRequired),
      path,
    },
  });
};
