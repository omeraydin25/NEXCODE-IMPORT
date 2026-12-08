<script>
import { GlButton, GlLink, GlSprintf } from '@gitlab/ui';

export default {
  name: 'PanelAlertPopover',
  components: {
    GlButton,
    GlLink,
    GlSprintf,
  },
  props: {
    description: {
      type: String,
      required: false,
      default: '',
    },
    descriptionLink: {
      type: String,
      required: false,
      default: '',
    },
    messages: {
      type: Array,
      required: false,
      default: () => [],
    },
    canRetry: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['retry'],
};
</script>

<template>
  <div>
    <gl-sprintf :message="description">
      <template #link="{ content }">
        <gl-link :href="descriptionLink" class="gl-text-sm">{{ content }}</gl-link>
      </template>
    </gl-sprintf>
    <ul v-if="messages.length" data-testid="alert-messages" class="gl-mb-0">
      <li v-for="(message, i) in messages" :key="`alert-message-${i}`">
        <span v-if="message.link && message.description">
          <gl-sprintf :message="message.description">
            <template #link="{ content }">
              <gl-link :href="message.link" class="gl-text-sm">{{ content }}</gl-link>
            </template>
          </gl-sprintf>
        </span>
        <span v-else>{{ message }}</span>
      </li>
    </ul>
    <gl-button v-if="canRetry" class="gl-mt-3 gl-block" @click="$emit('retry')">{{
      __('Retry')
    }}</gl-button>
  </div>
</template>
