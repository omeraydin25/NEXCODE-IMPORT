<script>
import { GlButton } from '@gitlab/ui';
import { sendDuoChatCommand, setAgenticMode } from 'ee/ai/utils';
import { s__, sprintf } from '~/locale';
import { SECURITY_ANALYST_AGENT } from '../constants';

export default {
  name: 'ImproveScanCoverageButton',
  components: {
    GlButton,
  },
  props: {
    fullPath: {
      type: String,
      required: true,
    },
    isProject: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  methods: {
    improveScanCoverage() {
      const message = this.isProject
        ? s__('SecurityConfiguration|Improve security scan coverage for the project "%{fullPath}".')
        : s__('SecurityConfiguration|Improve security scan coverage for the group "%{fullPath}".');
      const prompt = sprintf(message, { fullPath: this.fullPath }, false);

      // sendDuoChatCommand keeps the current chat mode, and the agent runs only in agentic mode.
      setAgenticMode();
      sendDuoChatCommand({
        question: prompt,
        agenticPrompt: prompt,
        resourceId: this.fullPath,
        agent: SECURITY_ANALYST_AGENT,
      });
    },
  },
};
</script>
<template>
  <gl-button
    icon="tanuki-ai"
    data-testid="improve-scan-coverage-button"
    @click="improveScanCoverage"
  >
    {{ s__('SecurityConfiguration|Improve my coverage') }}
  </gl-button>
</template>
