<script>
import { clamp } from 'lodash-es';
import { PLAN_READINESS_LEVELS } from './constants';
import { getVariantColor } from './utils';

export default {
  name: 'ReadinessBar',
  props: {
    readinessLevel: {
      type: Object,
      required: false,
      default: null,
      validator: (value) => Object.keys(PLAN_READINESS_LEVELS).includes(value.value),
    },
    score: {
      type: Number,
      required: false,
      default: null,
    },
    ariaLabel: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    pillBgClass() {
      return getVariantColor(this.readinessLevel.variant);
    },
    pillStyle() {
      return {
        width: `${clamp(this.score, 0, 100)}%`,
        backgroundColor: this.pillBgClass,
      };
    },
  },
};
</script>
<template>
  <span
    class="gl-relative gl-block gl-h-2 gl-w-11 gl-rounded-sm gl-bg-status-neutral"
    role="status"
    :aria-label="ariaLabel"
  >
    <span
      v-if="readinessLevel"
      class="gl-absolute gl-block gl-h-2 gl-rounded-sm"
      :style="pillStyle"
    ></span>
  </span>
</template>
