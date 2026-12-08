<script>
import { GlAlert, GlButton } from '@gitlab/ui';

export default {
  name: 'ConnectionErrorAlert',
  components: { GlAlert, GlButton },
  emits: ['retry'],
};
</script>

<template>
  <gl-alert
    variant="danger"
    :dismissible="false"
    :title="s__('DuoAgenticChat|Connection lost')"
    data-testid="connection-error-alert"
  >
    <p>{{ s__('DuoAgenticChat|GitLab Duo will resume once reconnected.') }}</p>
    <template #actions>
      <span>
        <gl-button
          variant="confirm"
          category="primary"
          size="small"
          data-testid="retry-button"
          @click="$emit('retry')"
        >
          {{ s__('DuoAgenticChat|Reconnect') }}
        </gl-button>
      </span>
    </template>
  </gl-alert>
</template>
