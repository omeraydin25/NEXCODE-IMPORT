<script>
import { GlButton, GlIcon, GlLink } from '@gitlab/ui';
import { n__, s__, sprintf } from '~/locale';
import { DEVELOPMENT_ITEMS_ANCHOR } from '~/work_items/constants';
import ViewSessionButton from 'ee/ai/shared/widgets/view_session_button.vue';
import ImplementationWidgetSegment from 'ee/vue_shared/components/work_items/implementation_widget_segment.vue';
import {
  BUILD_SEGMENT_LABELS,
  BUILD_STATE,
  BUILD_STATE_WARNING_ICONS,
  BUILD_STATES_IN_PROGRESS,
  BUILD_STATES_WITH_SESSION,
} from './constants';

export default {
  name: 'WorkplanBuildSegment',
  components: {
    GlButton,
    GlIcon,
    GlLink,
    ImplementationWidgetSegment,
    ViewSessionButton,
  },
  props: {
    state: {
      type: String,
      required: true,
      validator: (value) => Object.values(BUILD_STATE).includes(value),
    },
    mergeRequests: {
      type: Array,
      required: true,
    },
    sessionId: {
      type: Number,
      required: false,
      default: null,
    },
    hasError: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['retry'],
  computed: {
    label() {
      return BUILD_SEGMENT_LABELS[this.state];
    },
    warningIcon() {
      return BUILD_STATE_WARNING_ICONS[this.state];
    },
    showSessionButton() {
      return BUILD_STATES_WITH_SESSION.includes(this.state) && Boolean(this.sessionId);
    },
    showMergeRequestLink() {
      return !BUILD_STATES_IN_PROGRESS.includes(this.state) && this.mergeRequests.length > 0;
    },
    mergeRequestLink() {
      if (this.mergeRequests.length === 1) {
        return {
          href: this.mergeRequests[0].webPath,
          text: s__('AgentPlan|View merge request'),
        };
      }

      return {
        href: `#${DEVELOPMENT_ITEMS_ANCHOR}`,
        text: sprintf(
          n__(
            'AgentPlan|%{count} merge request',
            'AgentPlan|%{count} merge requests',
            this.mergeRequests.length,
          ),
          { count: this.mergeRequests.length },
        ),
      };
    },
  },
};
</script>

<template>
  <implementation-widget-segment
    :label="s__('AgentPlan|Build')"
    data-testid="workplan-build-segment"
  >
    <div class="gl-flex gl-flex-wrap gl-items-center gl-gap-x-4 gl-gap-y-2">
      <template v-if="hasError">
        <span
          class="gl-inline-flex gl-items-center gl-gap-2 gl-text-subtle"
          data-testid="build-error"
        >
          <gl-icon name="warning" :size="14" variant="warning" />
          {{ s__('AgentPlan|Build status could not be loaded.') }}
        </span>
        <gl-button variant="link" data-testid="build-retry-button" @click="$emit('retry')">
          {{ s__('AgentPlan|Try again') }}
        </gl-button>
      </template>
      <template v-else>
        <span
          class="gl-inline-flex gl-items-center gl-gap-2 gl-text-subtle"
          data-testid="build-status"
        >
          <gl-icon
            v-if="warningIcon"
            :name="warningIcon"
            :size="14"
            variant="warning"
            data-testid="build-warning-icon"
          />
          {{ label }}
        </span>
        <view-session-button
          v-if="showSessionButton"
          :session-id="sessionId"
          size="small"
          icon-only
          toggle
          class="-gl-my-2"
          data-testid="build-session-button"
        />
        <gl-link
          v-if="showMergeRequestLink"
          :href="mergeRequestLink.href"
          class="gl-inline-flex gl-items-center gl-gap-2"
          data-testid="build-merge-request-link"
        >
          <gl-icon name="merge-request" :size="14" />
          {{ mergeRequestLink.text }}
        </gl-link>
      </template>
    </div>
  </implementation-widget-segment>
</template>
