<script>
import { GlDisclosureDropdown } from '@gitlab/ui';

export default {
  name: 'HookTestDropdown',
  components: {
    GlDisclosureDropdown,
  },
  props: {
    items: {
      type: Array,
      required: true,
    },
    size: {
      type: String,
      required: false,
      default: undefined,
    },
  },
  computed: {
    webhookTriggers() {
      return this.items.map(({ text, href }) => ({
        text,
        href,
        extraAttrs: {
          'data-method': 'post',
        },
      }));
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown :toggle-text="__('Test')" :items="webhookTriggers" :size="size" />
</template>
