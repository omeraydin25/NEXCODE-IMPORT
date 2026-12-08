import { parseBoolean } from '@gitlab/frontend-utils';
import PipelineAccountVerificationAlert from 'ee/vue_shared/components/pipeline_account_verification_alert.vue';
import { s__ } from '~/locale';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';

export function initDuoAgentsPlatformVerificationAlert() {
  const el = document.querySelector('.js-duo-agents-platform-verification-alert');

  if (!el) {
    return null;
  }

  return initVueApp({
    el,
    name: 'DuoAgentsPlatformVerificationAlertRoot',
    provide: {
      identityVerificationRequired: parseBoolean(el.dataset.identityVerificationRequired),
      identityVerificationPath: el.dataset.identityVerificationPath,
    },
    component: PipelineAccountVerificationAlert,
    props: {
      title: s__(
        'IdentityVerification|Before you can use GitLab Duo Agent Platform, we need to verify your account.',
      ),
      // The alert replaces the page content, so it must not be dismissible
      // (dismissing would leave a blank page).
      dismissible: false,
    },
    attrs: { class: 'gl-mt-3' },
  });
}
