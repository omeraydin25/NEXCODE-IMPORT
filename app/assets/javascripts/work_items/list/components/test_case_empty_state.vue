<script>
import { GlEmptyState } from '@gitlab/ui';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';

export default {
  name: 'TestCaseEmptyState',
  components: {
    GlEmptyState,
  },
  mixins: [glSlotsMixin],
};
</script>

<template>
  <gl-empty-state
    :title="__('Improve quality with test cases')"
    :description="
      __('Create testing scenarios by defining project conditions in your development platform.')
    "
    illustration-name="empty-todos-md"
  >
    <template v-if="glSlots()['new-test-case-button']" #actions>
      <slot name="new-test-case-button" />
    </template>
  </gl-empty-state>
</template>
