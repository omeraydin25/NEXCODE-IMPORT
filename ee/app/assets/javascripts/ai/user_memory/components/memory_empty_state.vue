<script>
import { GlButton, GlEmptyState } from '@gitlab/ui';
import illustrationUrl from '@gitlab/svgs/dist/illustrations/tanuki-ai-md.svg?url';
import { focusDuoChatInput } from 'ee/ai/utils';
import { s__, sprintf } from '~/locale';

export default {
  name: 'MemoryEmptyState',
  components: { GlButton, GlEmptyState },
  props: {
    groupName: { type: String, required: false, default: '' },
  },
  emits: ['add'],
  computed: {
    title() {
      if (!this.groupName) return s__('DuoUserMemory|No memory yet');
      return sprintf(
        s__('DuoUserMemory|No memory in %{group} yet'),
        { group: this.groupName },
        false,
      );
    },
    description() {
      if (!this.groupName) {
        return s__('DuoUserMemory|Add what Duo should know when you work, or tell Duo in chat.');
      }
      return sprintf(
        s__(
          "DuoUserMemory|Add what Duo should know when you work in %{group}'s projects, or tell Duo in chat. Memory from your other top-level groups doesn't carry over.",
        ),
        { group: this.groupName },
        false,
      );
    },
  },
  methods: { focusDuoChatInput },
  illustrationUrl,
};
</script>

<template>
  <gl-empty-state :svg-path="$options.illustrationUrl" :title="title" :description="description">
    <template #actions>
      <gl-button variant="confirm" data-testid="add-memory-button" @click="$emit('add')">
        {{ s__('DuoUserMemory|Add memory') }}
      </gl-button>
      <gl-button class="gl-ml-3" data-testid="try-chat-button" @click="focusDuoChatInput">
        {{ s__('DuoUserMemory|Try in Duo Chat') }}
      </gl-button>
    </template>
  </gl-empty-state>
</template>
