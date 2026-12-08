<script>
import { GlLink, GlTooltipDirective, hideGlTooltip, showGlTooltip } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { getTimeago } from '~/lib/utils/datetime/timeago_utility';
import { AGENTS_PLATFORM_SHOW_ROUTE } from 'ee/ai/duo_agents_platform/router/constants';
import {
  formatAgentFlowTitle,
  formatAgentFlowTitleTooltip,
  formatAgentStatus,
  formatAgentStatusDescription,
  getFailureCause,
} from 'ee/ai/duo_agents_platform/utils';
import { isModifierKey } from '~/lib/utils/common_utils';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import AgentStatusIcon from 'ee/ai/shared/widgets/agent_status_icon.vue';
import { AGENT_PLATFORM_STATUS_FAILED } from 'ee/ai/duo_agents_platform/constants';

export default {
  name: 'AgentFlowListItem',
  components: { GlLink, AgentStatusIcon },
  directives: { GlTooltip: GlTooltipDirective },
  mixins: [glFeatureFlagsMixin()],
  props: {
    showProjectInfo: {
      required: false,
      type: Boolean,
      default: false,
    },
    item: {
      required: true,
      type: Object,
    },
  },
  data() {
    return { titleId: uniqueId('agent-session-title-') };
  },
  computed: {
    numericId() {
      return getIdFromGraphQLId(this.item.id);
    },
    title() {
      return formatAgentFlowTitle(this.item.title, this.item.workflowDefinition);
    },
    tooltipText() {
      return formatAgentFlowTitleTooltip(this.title, this.numericId);
    },
    linkHoverStyles() {
      return [
        'hover:gl-bg-[--gl-action-neutral-background-color-hover]',
        'hover:gl-no-underline',
        'focus-visible:gl-no-underline',
        'active:gl-no-underline',
        'focus-visible:active:gl-no-underline',
      ];
    },
    sessionRoute() {
      return { name: this.$options.showRoute, params: { id: this.numericId } };
    },
    sessionUrl() {
      if (!this.item.project?.id && !this.glFeatures.dapGroupSessionLinks) return null;
      return this.item.webPath || null;
    },
    humanStatus() {
      return formatAgentStatus(this.item.humanStatus);
    },
    isFailed() {
      return this.item.status === AGENT_PLATFORM_STATUS_FAILED;
    },
    failureCause() {
      return getFailureCause(this.item);
    },
    statusDescription() {
      return formatAgentStatusDescription(this.item.status, this.failureCause);
    },
  },
  methods: {
    handleItemSelected(event) {
      if (isModifierKey(event)) return;
      event.preventDefault();
      this.$router.push(this.sessionRoute);
    },
    // The tooltip anchors to the title so it sits over the text, but the link is the focus target.
    // Bound to focus/blur rather than focusin/focusout so a focusable child (the timestamp in the
    // inbox row has its own tooltip) does not bubble into this one.
    showTitleTooltip() {
      showGlTooltip(this.titleId);
    },
    hideTitleTooltip() {
      hideGlTooltip(this.titleId);
    },
    formatTimestamp(timestamp) {
      try {
        return getTimeago().format(timestamp);
      } catch {
        return timestamp || '';
      }
    },
  },
  showRoute: AGENTS_PLATFORM_SHOW_ROUTE,
};
</script>
<template>
  <gl-link
    :href="sessionUrl"
    class="gl-flex gl-gap-3 gl-p-4"
    :class="linkHoverStyles"
    @click="handleItemSelected"
    @focus="showTitleTooltip"
    @blur="hideTitleTooltip"
  >
    <div class="gl-flex gl-h-6 gl-w-6 gl-shrink-0 gl-items-center gl-justify-center">
      <agent-status-icon :status="item.status" :label="statusDescription" />
    </div>
    <div class="gl-flex gl-min-w-0 gl-grow gl-flex-col gl-gap-2">
      <div class="gl-flex gl-min-h-6 gl-min-w-0 gl-items-center gl-gap-2">
        <strong
          :id="titleId"
          v-gl-tooltip
          data-testid="item-title"
          class="gl-min-w-0 gl-truncate gl-text-strong"
          :title="tooltipText"
          >{{ title }}</strong
        >
        <span
          v-if="showProjectInfo && item.project"
          class="gl-shrink-0 gl-text-subtle"
          data-testid="item-project"
        >
          {{ item.project.name }}
        </span>
      </div>
      <div class="gl-flex gl-items-center gl-gap-2 gl-text-subtle">
        <span aria-hidden="true" data-testid="item-status">{{ humanStatus }}</span>
        <span aria-hidden="true">·</span>
        <span data-testid="item-updated-date">{{ formatTimestamp(item.updatedAt) }}</span>
      </div>
      <div
        v-if="isFailed && failureCause"
        class="gl-min-w-0 gl-truncate gl-text-subtle"
        data-testid="item-failure-cause"
      >
        {{ failureCause }}
      </div>
    </div>
  </gl-link>
</template>
