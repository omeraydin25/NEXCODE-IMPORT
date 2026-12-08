<script>
import { GlButton } from '@gitlab/ui';
import { isExternal } from '~/lib/utils/url_utility';
import { CTA_TYPE_LEARN_MORE } from './constants';

export default {
  name: 'FeatureLibraryUpgradeCta',
  components: { GlButton },
  props: {
    cta: {
      type: Object,
      required: true,
    },
  },
  emits: ['click'],
  computed: {
    target() {
      return this.cta.new_tab || isExternal(this.cta.url) ? '_blank' : undefined;
    },
    isLearnMore() {
      return this.cta.type === CTA_TYPE_LEARN_MORE;
    },
    variant() {
      return this.isLearnMore ? 'default' : 'confirm';
    },
    icon() {
      return this.isLearnMore ? 'external-link' : '';
    },
  },
};
</script>

<template>
  <gl-button
    :variant="variant"
    :icon="icon"
    :href="cta.url"
    :target="target"
    :aria-label="cta.aria_label"
    data-testid="feature-library-cta-button"
    @click="$emit('click', cta.type)"
  >
    {{ cta.text }}
  </gl-button>
</template>
