<script>
import { GlIcon, GlLink } from '@gitlab/ui';

export default {
  name: 'ValueStreamsDashboardLink',
  components: { GlIcon, GlLink },
  props: {
    requestPath: {
      type: String,
      required: true,
    },
  },
};
</script>
<template>
  <div class="gl-flex gl-flex-col" data-testid="vsd-link">
    <div class="gl-mb-2 gl-flex">
      <span>{{ __('Related') }}</span>
    </div>
    <div class="gl-flex gl-items-baseline">
      <gl-link :href="requestPath">{{ __('Value stream dashboard (DORA)') }}</gl-link
      >&nbsp;<gl-icon name="dashboard" />
    </div>
  </div>
</template>
