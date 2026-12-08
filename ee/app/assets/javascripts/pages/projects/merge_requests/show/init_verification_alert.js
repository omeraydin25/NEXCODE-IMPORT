import { parseBoolean } from '@gitlab/frontend-utils';
import PipelineAccountVerificationAlert from 'ee/vue_shared/components/pipeline_account_verification_alert.vue';
import { s__ } from '~/locale';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';

export function initVerificationAlert() {
  const el = document.querySelector('.js-verification-alert');

  if (!el) {
    return null;
  }

  return initVueApp({
    el,
    name: 'PipelineAccountVerificationAlertRoot',
    provide: {
      identityVerificationRequired: parseBoolean(el.dataset.identityVerificationRequired),
      identityVerificationPath: el.dataset.identityVerificationPath,
    },
    component: PipelineAccountVerificationAlert,
    props: {
      title: s__('IdentityVerification|Verify your identity to run this pipeline'),
      description: s__(
        'IdentityVerification|This step is separate from the verification you completed during registration.',
      ),
      buttonText: s__('IdentityVerification|Verify identity'),
    },
    attrs: { class: 'gl-mt-3' },
  });
}
