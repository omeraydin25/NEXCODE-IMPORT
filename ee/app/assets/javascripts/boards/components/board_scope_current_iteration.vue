<script>
import { GlFormCheckbox } from '@gitlab/ui';
import { IterationIDs, CURRENT_ITERATION } from '../constants';

export default {
  name: 'BoardScopeCurrentIteration',
  components: {
    GlFormCheckbox,
  },
  props: {
    canAdminBoard: {
      type: Boolean,
      required: true,
    },
    iterationId: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['set-iteration'],
  data() {
    return {
      checked: this.iterationId === IterationIDs.CURRENT,
    };
  },
  methods: {
    handleToggle() {
      this.checked = !this.checked;
      const iteration = this.checked ? CURRENT_ITERATION : { id: null };
      this.$emit('set-iteration', iteration);
    },
  },
};
</script>

<template>
  <div class="block iteration">
    <div class="title gl-mb-3">
      {{ __('Iteration') }}
    </div>
    <gl-form-checkbox
      :disabled="!canAdminBoard"
      :checked="checked"
      class="gl-text-subtle"
      @change="handleToggle"
      >{{ __('Scope board to current iteration') }}
    </gl-form-checkbox>
  </div>
</template>
