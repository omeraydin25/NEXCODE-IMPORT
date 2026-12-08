<script>
import { GlAlert, GlButton, GlLoadingIcon, GlTooltipDirective } from '@gitlab/ui';
import { QUEUED_PROMPT_STATUS_FAILED, QUEUED_PROMPT_STATUS_SENDING } from '../constants';

export default {
  name: 'QueuedPromptMessage',
  components: {
    GlAlert,
    GlButton,
    GlLoadingIcon,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    content: {
      type: String,
      required: true,
    },
    /**
     * Set by a `drainMode: 'all'` PromptQueue once it handed the prompt over: `sending`
     * or `failed`.
     */
    status: {
      type: String,
      required: false,
      default: null,
    },
    /**
     * Why sending failed, shown in place of the generic notice.
     */
    errorMessage: {
      type: String,
      required: false,
      default: '',
    },
    /**
     * False when sending again can't succeed: the alert then offers only removing it.
     */
    retryable: {
      type: Boolean,
      required: false,
      default: true,
    },
    /**
     * Whether this prompt carries its batch's label and alert. A batch shows them once,
     * on its last prompt.
     */
    showStatus: {
      type: Boolean,
      required: false,
      default: true,
    },
  },
  emits: ['remove', 'retry'],
  computed: {
    isSending() {
      return this.status === QUEUED_PROMPT_STATUS_SENDING;
    },
    isFailed() {
      return this.status === QUEUED_PROMPT_STATUS_FAILED;
    },
  },
};
</script>
<template>
  <div class="gl-flex gl-flex-col gl-items-end" data-testid="queued-prompt-message">
    <div class="gl-flex gl-items-center gl-gap-2">
      <gl-button
        v-if="!isSending"
        v-gl-tooltip
        category="tertiary"
        variant="default"
        icon="close"
        size="small"
        :title="__('Remove')"
        :aria-label="s__('DuoAgenticChat|Remove queued prompt')"
        data-testid="queued-prompt-remove-button"
        @click="$emit('remove')"
      />
      <div
        class="duo-chat-queued-message gl-rounded-2xl gl-p-4 gl-italic gl-break-anywhere"
        :class="{ 'gl-opacity-5': isSending }"
        data-testid="queued-prompt-content"
      >
        {{ content }}
      </div>
    </div>
    <gl-alert
      v-if="isFailed && showStatus"
      variant="danger"
      :dismissible="false"
      class="gl-mt-2"
      data-testid="queued-prompt-error"
    >
      {{ errorMessage || s__('DuoAgenticChat|Not sent. Something went wrong.') }}
      <template v-if="retryable" #actions>
        <gl-button
          size="small"
          data-track-id="queued-prompt-retry"
          data-testid="queued-prompt-retry-button"
          @click="$emit('retry')"
        >
          {{ __('Retry') }}
        </gl-button>
      </template>
    </gl-alert>
    <span
      v-else-if="showStatus || !status"
      class="gl-mt-1 gl-flex gl-items-center gl-gap-2 gl-text-sm gl-text-subtle"
      data-testid="queued-prompt-label"
    >
      <template v-if="isSending">
        <gl-loading-icon size="sm" inline />
        {{ s__('DuoAgenticChat|Sending') }}
      </template>
      <template v-else>{{ s__('DuoAgenticChat|Queued') }}</template>
    </span>
  </div>
</template>
