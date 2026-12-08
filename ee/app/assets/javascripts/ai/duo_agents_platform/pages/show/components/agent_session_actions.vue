<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { s__ } from '~/locale';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  AGENT_PLATFORM_CANCELABLE_STATUSES,
  AGENT_PLATFORM_RETRYABLE_STATUSES,
  CANCEL_SESSION_ICON,
  RETRY_SESSION_ICON,
} from 'ee/ai/duo_agents_platform/constants';

export default {
  name: 'AgentSessionActions',
  components: {
    GlButton,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin()],
  props: {
    status: {
      type: String,
      required: false,
      default: null,
    },
    canUpdateWorkflow: {
      type: Boolean,
      required: false,
      default: false,
    },
    canRestartWorkflow: {
      type: Boolean,
      required: false,
      default: false,
    },
    hasProject: {
      type: Boolean,
      required: false,
      default: false,
    },
    isRetrying: {
      type: Boolean,
      required: false,
      default: false,
    },
    readOnly: {
      type: Boolean,
      required: false,
      default: false,
    },
    displayMinimal: {
      type: Boolean,
      required: false,
      default: false,
    },
    iconButtonCategory: {
      type: String,
      required: false,
      default: 'primary',
    },
    retryAriaLabel: {
      type: String,
      required: false,
      default: '',
    },
    showDetailsToggle: {
      type: Boolean,
      required: false,
      default: false,
    },
    detailsExpanded: {
      type: Boolean,
      required: false,
      default: true,
    },
    detailsDrawerId: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['cancel-session', 'retry-session', 'toggle-details'],
  computed: {
    canCancelSession() {
      return !this.readOnly && AGENT_PLATFORM_CANCELABLE_STATUSES.includes(this.status);
    },
    cancelSessionLabel() {
      return s__('DuoAgentsPlatform|Cancel session');
    },
    cancelTooltip() {
      if (!this.canUpdateWorkflow) {
        return s__('DuoAgentsPlatform|You do not have permission to cancel this session.');
      }
      return this.displayMinimal ? this.cancelSessionLabel : '';
    },
    showRetrySession() {
      if (this.readOnly || !this.glFeatures.dapSessionRestarts) return false;

      return (
        this.canRestartWorkflow ||
        (this.hasProject && AGENT_PLATFORM_RETRYABLE_STATUSES.includes(this.status))
      );
    },
    retrySessionLabel() {
      return s__('DuoAgentPlatform|Retry session');
    },
    retryTooltip() {
      if (!this.canRestartWorkflow) {
        return s__('DuoAgentPlatform|You do not have permission to retry this session.');
      }
      return this.displayMinimal ? this.retrySessionLabel : '';
    },
  },
  CANCEL_SESSION_ICON,
  RETRY_SESSION_ICON,
};
</script>
<template>
  <div class="gl-flex gl-items-center gl-gap-3">
    <template v-if="canCancelSession">
      <gl-button
        v-if="displayMinimal"
        v-gl-tooltip
        :icon="$options.CANCEL_SESSION_ICON"
        :category="iconButtonCategory"
        size="small"
        :title="cancelTooltip"
        :aria-label="cancelSessionLabel"
        :disabled="!canUpdateWorkflow"
        data-testid="cancel-session-icon-button"
        @click="$emit('cancel-session')"
      />
      <gl-button
        v-else
        v-gl-tooltip
        category="secondary"
        variant="danger"
        :title="cancelTooltip"
        :disabled="!canUpdateWorkflow"
        data-testid="cancel-session-button"
        @click="$emit('cancel-session')"
      >
        {{ cancelSessionLabel }}
      </gl-button>
    </template>
    <template v-if="showRetrySession">
      <gl-button
        v-if="displayMinimal"
        v-gl-tooltip
        :icon="$options.RETRY_SESSION_ICON"
        :category="iconButtonCategory"
        size="small"
        :title="retryTooltip"
        :aria-label="retryAriaLabel || retrySessionLabel"
        :disabled="!canRestartWorkflow"
        :loading="isRetrying"
        data-testid="retry-session-icon-button"
        @click="$emit('retry-session')"
      />
      <gl-button
        v-else
        v-gl-tooltip
        category="secondary"
        variant="confirm"
        :title="retryTooltip"
        :disabled="!canRestartWorkflow"
        :loading="isRetrying"
        data-testid="retry-session-button"
        @click="$emit('retry-session')"
      >
        {{ retrySessionLabel }}
      </gl-button>
    </template>
    <gl-button
      v-if="showDetailsToggle"
      v-gl-tooltip
      icon="chevron-double-lg-left"
      :title="s__('DuoAgentPlatform|Session details')"
      :aria-label="s__('DuoAgentPlatform|Session details')"
      :aria-expanded="detailsExpanded.toString()"
      :aria-controls="detailsDrawerId"
      data-testid="toggle-session-details-button"
      @click="$emit('toggle-details')"
    />
  </div>
</template>
