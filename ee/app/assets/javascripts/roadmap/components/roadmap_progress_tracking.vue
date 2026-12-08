<script>
import { GlFormGroup, GlFormRadioGroup, GlToggle } from '@gitlab/ui';

import { __ } from '~/locale';
import { PROGRESS_TRACKING_OPTIONS } from '../constants';

export default {
  name: 'RoadmapProgressTracking',
  components: {
    GlFormGroup,
    GlFormRadioGroup,
    GlToggle,
  },
  props: {
    progressTracking: {
      type: String,
      required: true,
    },
    isProgressTrackingActive: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['set-progress-tracking'],
  methods: {
    handleProgressTrackingChange(option) {
      if (option !== this.progressTracking) {
        this.$emit('set-progress-tracking', { progressTracking: option });
      }
    },
  },
  i18n: {
    toggleLabel: __('Display progress of child issues'),
  },
  PROGRESS_TRACKING_OPTIONS,
};
</script>

<template>
  <div>
    <gl-form-group
      class="gl-mb-0"
      :label="__('Progress tracking')"
      label-class="!gl-pb-2"
      data-testid="roadmap-progress-tracking"
    >
      <gl-toggle
        :value="isProgressTrackingActive"
        :label="$options.i18n.toggleLabel"
        @change="
          $emit('set-progress-tracking', { isProgressTrackingActive: !isProgressTrackingActive })
        "
      >
        <template #label>
          <span class="gl-font-normal">{{ $options.i18n.toggleLabel }}</span>
        </template>
      </gl-toggle>
      <gl-form-radio-group
        v-if="isProgressTrackingActive"
        :checked="progressTracking"
        stacked
        :options="$options.PROGRESS_TRACKING_OPTIONS"
        class="gl-mt-3"
        @change="handleProgressTrackingChange"
      />
    </gl-form-group>
  </div>
</template>
