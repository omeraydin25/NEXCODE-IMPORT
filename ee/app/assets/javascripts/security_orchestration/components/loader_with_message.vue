<script>
import { GlLoadingIcon } from '@gitlab/ui';
import { s__ } from '~/locale';

export default {
  name: 'LoaderWithMessage',
  components: {
    GlLoadingIcon,
  },
  props: {
    message: {
      type: String,
      required: false,
      default: '',
    },
  },
  computed: {
    loadingMessage() {
      return this.message || s__('SecurityOrchestration|Fetching the scope information.');
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-items-baseline gl-gap-3">
    <gl-loading-icon inline />
    <span data-testid="loading-text">{{ loadingMessage }}</span>
  </div>
</template>
