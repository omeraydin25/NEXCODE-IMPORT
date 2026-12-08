<script>
import { USER_MEMORY_DISABLED_ERROR } from '../constants';
import MemoryLockNotice from './memory_lock_notice.vue';

export default {
  name: 'MemoryLock',
  components: { MemoryLockNotice },
  props: {
    namespaceId: {
      type: String,
      required: false,
      default: null,
    },
    groupName: {
      type: String,
      required: false,
      default: '',
    },
    // On GitLab.com only the top-level group setting turns memory off. On
    // self-managed and Dedicated only the instance setting does (ADR 014).
    lockedByGroup: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return { locked: false };
  },
  watch: {
    // Top-level group names are not unique, so reset on the group id.
    namespaceId() {
      this.locked = false;
    },
  },
  methods: {
    onSaveError(message = '') {
      if (message.includes(USER_MEMORY_DISABLED_ERROR)) this.locked = true;
    },
    onSave() {
      this.locked = false;
    },
  },
};
</script>

<template>
  <div>
    <memory-lock-notice v-if="locked" :group-name="groupName" :locked-by-group="lockedByGroup" />
    <slot v-bind="{ onSaveError, onSave }" />
  </div>
</template>
