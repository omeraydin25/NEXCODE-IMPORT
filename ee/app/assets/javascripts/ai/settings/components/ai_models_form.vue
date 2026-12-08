<script>
import { GlSprintf, GlFormCheckbox } from '@gitlab/ui';
import PromoPageLink from '~/vue_shared/components/promo_page_link/promo_page_link.vue';

export default {
  name: 'AiModelsForm',
  components: {
    GlSprintf,
    PromoPageLink,
    GlFormCheckbox,
  },
  inject: ['betaSelfHostedModelsEnabled'],
  emits: ['change'],
  // eslint-disable-next-line @gitlab/no-hardcoded-urls -- External GitLab handbook URL used with PromoPageLink, which prepends the about.gitlab.com base URL
  testingAgreementPath: '/handbook/legal/testing-agreement/',
  data() {
    return {
      aiModelsEnabled: this.betaSelfHostedModelsEnabled,
    };
  },
  methods: {
    checkBoxChanged(value) {
      this.$emit('change', value);
    },
  },
};
</script>
<template>
  <div>
    <h3 class="gl-text-base">{{ s__('AiPowered|Self-hosted beta models and features') }}</h3>
    <gl-form-checkbox v-model="aiModelsEnabled" @change="checkBoxChanged">
      <span data-testid="label">{{
        s__('AiPowered|Use beta models and features in GitLab Duo Self-Hosted')
      }}</span>
      <template #help>
        <gl-sprintf
          :message="
            s__(
              'AiPowered|Enabling self-hosted beta models and features is your acceptance of the %{linkStart}GitLab Testing Agreement%{linkEnd}.',
            )
          "
        >
          <template #link="{ content }">
            <promo-page-link
              :path="$options.testingAgreementPath"
              target="_blank"
              rel="noopener noreferrer"
            >
              {{ content }}
            </promo-page-link>
          </template>
        </gl-sprintf>
      </template>
    </gl-form-checkbox>
  </div>
</template>
