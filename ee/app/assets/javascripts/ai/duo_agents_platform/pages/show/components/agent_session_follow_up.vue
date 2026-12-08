<script>
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { s__ } from '~/locale';
import { HTTP_STATUS_CONFLICT, HTTP_STATUS_FORBIDDEN } from '~/lib/utils/http_status';
import { resumeWorkflow } from 'ee/rest_api';
import PromptComposer from 'ee/ai/duo_agentic_chat/components/prompt_composer/prompt_composer.vue';
import PromptQueue from 'ee/ai/duo_agentic_chat/components/prompt_queue.vue';
import QueuedPromptMessage from 'ee/ai/duo_agentic_chat/components/queued_prompt_message.vue';
import {
  AGENT_PLATFORM_STATUS_IDLE,
  DUO_AGENT_PLATFORM_POLLING_INTERVAL,
} from 'ee/ai/duo_agents_platform/constants';

// Sends everything queued as one follow-up, because each turn costs a CI job. The server decides:
// a 409 puts the batch back until the next session update, or a slowing timer when none comes.
const BUSY_RETRY_MAX_DELAY = 60000;
// The third 409 comes about 30 s after the first (10 s + 20 s), when the page says the session is busy.
const BUSY_NOTICE_AFTER_CONFLICTS = 3;

export default {
  name: 'AgentSessionFollowUp',
  components: {
    PromptComposer,
    PromptQueue,
    QueuedPromptMessage,
  },
  props: {
    workflowId: {
      type: String,
      required: true,
    },
    status: {
      type: String,
      required: true,
    },
    /**
     * Changes with every session update the page receives, which is when a batch the
     * server turned down may go again.
     */
    sessionUpdateCount: {
      type: Number,
      required: true,
    },
    storageKey: {
      type: String,
      required: true,
    },
  },
  emits: ['sent'],
  data() {
    return {
      queuedPrompts: [],
      isWaitingForUpdate: false,
      conflictCount: 0,
    };
  },
  computed: {
    canSend() {
      return this.status === AGENT_PLATFORM_STATUS_IDLE && !this.isWaitingForUpdate;
    },
    busyNotice() {
      return this.conflictCount >= BUSY_NOTICE_AFTER_CONFLICTS
        ? s__('DuoAgentPlatform|Waiting to send. The session is busy.')
        : '';
    },
    userId() {
      return window.gon?.current_user_id ? String(window.gon.current_user_id) : null;
    },
  },
  watch: {
    sessionUpdateCount: 'stopWaiting',
  },
  beforeUnmount() {
    clearTimeout(this.waitTimeout);
  },
  methods: {
    waitForUpdate(delay = DUO_AGENT_PLATFORM_POLLING_INTERVAL) {
      this.isWaitingForUpdate = true;
      clearTimeout(this.waitTimeout);
      this.waitTimeout = setTimeout(this.stopWaiting, delay);
    },
    stopWaiting() {
      clearTimeout(this.waitTimeout);
      this.isWaitingForUpdate = false;
    },
    async enqueue(prompt) {
      this.$refs.queue.enqueue(prompt);
      await this.$nextTick();
      this.$refs.queue.drain();
    },
    async send(prompts) {
      const text = prompts.map((prompt) => prompt.text).join('\n\n');
      // Whatever the answer, the status the page holds predates it.
      this.waitForUpdate();

      try {
        await resumeWorkflow(this.workflowId, { humanApproval: false, humanMessage: text });
        this.conflictCount = 0;
        this.$refs.queue?.acknowledge();
        this.$emit('sent', text);
      } catch (error) {
        const status = error.response?.status;
        if (status === HTTP_STATUS_CONFLICT) {
          this.conflictCount += 1;
          this.waitForUpdate(
            Math.min(
              DUO_AGENT_PLATFORM_POLLING_INTERVAL * 2 ** (this.conflictCount - 1),
              BUSY_RETRY_MAX_DELAY,
            ),
          );
          this.$refs.queue?.requeue();
          return;
        }

        this.conflictCount = 0;
        // Nothing changed on the server, so Retry may send straight away.
        this.stopWaiting();
        // The server refuses a message for good: the session ended, or a local client holds it.
        // Its text is raw API English, so the page says it in its own words.
        const isRefused = status === HTTP_STATUS_FORBIDDEN;
        this.$refs.queue?.fail({
          message: isRefused
            ? s__("DuoAgentPlatform|Not sent. This session can't take messages.")
            : '',
          retryable: !isRefused,
        });
        if (!isRefused) Sentry.captureException(error);
      }
    },
    remove(id) {
      this.$refs.queue.remove(id);
    },
    retry() {
      this.$refs.queue.retry();
    },
    isLastOfBatch(item, index) {
      return !item.batchId || this.queuedPrompts[index + 1]?.batchId !== item.batchId;
    },
  },
};
</script>
<template>
  <div data-testid="agent-session-follow-up">
    <prompt-queue
      ref="queue"
      :can-send="canSend"
      :workflow-id="workflowId"
      :storage-key="storageKey"
      drain-mode="all"
      @change="queuedPrompts = $event"
      @send="send"
    />
    <!-- The box is pinned, so a long queue scrolls instead of covering the conversation. -->
    <div class="gl-max-h-48 gl-overflow-y-auto">
      <queued-prompt-message
        v-for="(item, index) in queuedPrompts"
        :key="item.id"
        class="gl-mb-5"
        :content="item.prompt.text"
        :status="item.status"
        :error-message="item.error?.message"
        :retryable="item.error?.retryable !== false"
        :show-status="isLastOfBatch(item, index)"
        @remove="remove(item.id)"
        @retry="retry"
      />
    </div>
    <p
      v-if="busyNotice && queuedPrompts.length"
      class="gl-mb-5 gl-text-right gl-text-sm gl-text-subtle"
      data-testid="follow-up-busy-notice"
    >
      {{ busyNotice }}
    </p>
    <prompt-composer
      :user-id="userId"
      :thread-id="workflowId"
      :can-send-prompt="canSend"
      :should-auto-focus-input="false"
      :chat-prompt-placeholder="s__('DuoAgentPlatform|Reply to keep going…')"
      @send-chat-prompt="enqueue"
      @queue-chat-prompt="enqueue"
    />
  </div>
</template>
