import { RuleTester } from 'eslint';
import vueEslintParser from 'vue-eslint-parser';
import { mfeNoHostGlobals } from '../../../../../tooling/eslint-config/eslint-local-rules/mfe_no_host_globals';

const ruleTester = new RuleTester({
  languageOptions: {
    parser: vueEslintParser,
    ecmaVersion: 2022,
    sourceType: 'module',
    globals: { gon: false },
  },
});

ruleTester.run('mfe-no-host-globals', mfeNoHostGlobals, {
  valid: [
    {
      // Data passed in through props and provide.
      filename: 'test.vue',
      code: `
<script>
export default {
  inject: ['namespaceFullPath'],
  props: { featureEnabled: { type: Boolean, required: true } },
};
</script>
<template>
  <div v-if="featureEnabled">{{ namespaceFullPath }}</div>
</template>
      `,
    },
    {
      // The component's own DOM is not the page.
      filename: 'test.vue',
      code: `
<script>
export default {
  mounted() {
    this.$el.querySelector('input').focus();
  },
};
</script>
      `,
    },
    {
      // A local binding named gon is not the global.
      filename: 'test.js',
      code: `
const gon = { features: {} };
export const features = gon.features;
      `,
    },
    {
      filename: 'test.js',
      code: `
document.addEventListener('click', () => {});
export const { body } = document;
      `,
    },
  ],
  invalid: [
    {
      filename: 'test.js',
      code: 'export const url = gon.gitlab_url;',
      errors: [{ messageId: 'gon' }],
    },
    {
      filename: 'test.js',
      code: 'export const url = window.gon.gitlab_url;',
      errors: [{ messageId: 'gon' }],
    },
    {
      // Without the configured global, the read is still caught.
      filename: 'test.js',
      languageOptions: { globals: { gon: 'off' } },
      code: 'export const url = gon.gitlab_url;',
      errors: [{ messageId: 'gon' }],
    },
    {
      filename: 'test.js',
      code: `
export const getPath = (el) => el.dataset.fullPath;
export const getProps = (el) => ({ ...el.dataset });
      `,
      errors: [{ messageId: 'dataset' }, { messageId: 'dataset' }],
    },
    {
      filename: 'test.js',
      code: `
export const a = document.querySelector('.js-a');
export const b = document.querySelectorAll('.js-b');
export const c = document.getElementById('c');
      `,
      errors: [
        { messageId: 'documentQuery', data: { method: 'querySelector' } },
        { messageId: 'documentQuery', data: { method: 'querySelectorAll' } },
        { messageId: 'documentQuery', data: { method: 'getElementById' } },
      ],
    },
    {
      filename: 'test.vue',
      code: `
<script>
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';

export default {
  mixins: [glFeatureFlagsMixin()],
  computed: {
    showBanner() {
      return this.glFeatures.someFlag;
    },
  },
};
</script>
<template>
  <div v-if="glFeatures.otherFlag"></div>
</template>
      `,
      errors: [{ messageId: 'glFeatures' }, { messageId: 'glFeatures' }],
    },
    {
      filename: 'test.vue',
      code: `
<script>
export default {
  computed: {
    fullPath() {
      return this.$el.parentElement.dataset.fullPath;
    },
  },
};
</script>
      `,
      errors: [{ messageId: 'dataset' }],
    },
  ],
});
