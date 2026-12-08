<script>
import { GlButton } from '@gitlab/ui';
import { DUO_CHAT_EVENT_TOOL_COMPLETED } from '@gitlab-mfe/context';
import { openDuoChatWithAgent } from 'ee/ai/utils';
import { onDuoChatEvent } from 'ee/ai/duo_chat_host';
import duoChatAvailableQuery from '../../graphql/duo_chat_available.query.graphql';

export default {
  name: 'OpenAgenticChatButton',
  components: {
    GlButton,
  },
  props: {
    buttonText: {
      type: String,
      required: true,
    },
    resourceId: {
      type: String,
      required: true,
    },
    agent: {
      type: Object,
      required: true,
    },
    welcomeMessage: {
      type: String,
      required: false,
      default: null,
    },
    predefinedPrompts: {
      type: Array,
      required: false,
      default: null,
    },
    predefinedPromptTrackingLabels: {
      type: Array,
      required: false,
      default: null,
    },
    buttonOptions: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    icon: {
      type: String,
      required: false,
      default: 'tanuki-ai',
    },
    additionalContext: {
      type: Array,
      required: false,
      default: null,
    },
  },
  apollo: {
    duoChatAvailable: {
      query: duoChatAvailableQuery,
      update(data) {
        return data?.currentUser?.duoChatAvailable ?? false;
      },
      error() {
        this.duoChatAvailable = false;
      },
    },
  },
  emits: ['click', 'tool-completed'],
  data() {
    return {
      duoChatAvailable: false,
    };
  },
  mounted() {
    this.disposeToolCompleted = onDuoChatEvent(DUO_CHAT_EVENT_TOOL_COMPLETED, this.onToolCompleted);
  },
  beforeUnmount() {
    this.disposeToolCompleted();
  },
  methods: {
    onClick() {
      this.$emit('click');
      openDuoChatWithAgent({
        agent: this.agent,
        resourceId: this.resourceId,
        welcomeMessage: this.welcomeMessage,
        predefinedPrompts: this.predefinedPrompts,
        predefinedPromptTrackingLabels: this.predefinedPromptTrackingLabels,
        additionalContext: this.additionalContext,
      });
    },
    onToolCompleted(payload) {
      this.$emit('tool-completed', payload);
    },
  },
};
</script>
<template>
  <gl-button v-if="duoChatAvailable" :icon="icon" v-bind="buttonOptions" @click="onClick">{{
    buttonText
  }}</gl-button>
</template>
