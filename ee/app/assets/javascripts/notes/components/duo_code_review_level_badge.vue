<script>
import { GlBadge } from '@gitlab/ui';
import { DUO_CODE_REVIEW_LEVEL_LABELS } from '../constants';

export default {
  name: 'DuoCodeReviewLevelBadge',
  components: {
    GlBadge,
  },
  props: {
    level: {
      type: String,
      required: true,
    },
  },
  computed: {
    levelLabel() {
      return DUO_CODE_REVIEW_LEVEL_LABELS[this.level];
    },
  },
};
</script>

<template>
  <gl-badge v-if="levelLabel" variant="neutral" data-testid="duo-code-review-level-badge">
    {{ levelLabel }}
  </gl-badge>
</template>
