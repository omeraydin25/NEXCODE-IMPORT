<script>
import { GlNavItem } from '@gitlab/ui';

export default {
  name: 'WikiSidebarHeader',
  components: { GlNavItem },
  props: {
    pagesListExpanded: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['toggle-pages-list'],
};
</script>

<template>
  <h3 class="gl-mb-0 gl-mt-2 gl-text-base">
    <gl-nav-item
      is-parent
      :expanded="pagesListExpanded"
      data-testid="expand-pages-list"
      @click="$emit('toggle-pages-list')"
    >
      <span class="gl-font-semibold gl-text-default">{{ s__('Wiki|Pages') }}</span>
    </gl-nav-item>
  </h3>
</template>
