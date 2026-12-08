<script>
import { GlAlert } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';

export default {
  name: 'MemoryLockNotice',
  components: { GlAlert },
  props: {
    groupName: {
      type: String,
      required: false,
      default: '',
    },
    lockedByGroup: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    title() {
      if (!this.lockedByGroup) return s__('DuoUserMemory|Your administrator turned off memory');

      return this.withGroup(s__('DuoUserMemory|An Owner turned off memory for %{group}'));
    },
    body() {
      if (!this.lockedByGroup) {
        return s__(
          "DuoUserMemory|Your saved text is kept, but Duo won't use it or save anything new. To use memory, ask your administrator to turn it on.",
        );
      }
      return this.withGroup(
        s__(
          "DuoUserMemory|Your saved text is kept, but Duo won't use it or save anything new in %{group}'s projects. To use memory here, ask an Owner of %{group} to turn it on.",
        ),
      );
    },
  },
  methods: {
    withGroup(message) {
      return sprintf(message, { group: this.groupName }, false);
    },
  },
};
</script>

<template>
  <gl-alert
    variant="info"
    :title="title"
    :dismissible="false"
    class="gl-mb-5"
    data-testid="memory-lock-notice"
  >
    {{ body }}
  </gl-alert>
</template>
