<script>
import { GlFilteredSearchToken } from '@gitlab/ui';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';

export default {
  name: 'PipelineNameToken',
  components: {
    GlFilteredSearchToken,
  },
  mixins: [glListenersMixin],
  // gitlab-ui splits input at spaces unless termsAsTokens keeps multi-word names in one token.
  // https://gitlab.com/gitlab-org/gitlab-ui/-/issues/2381
  provide: {
    termsAsTokens: () => true,
  },
  inheritAttrs: false,
};
</script>

<template>
  <gl-filtered-search-token v-bind="$attrs" v-on="glListeners()" />
</template>
