<script>
import { GlButton, GlIcon, GlPopover } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { s__, sprintf } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { BV_HIDE_POPOVER } from '~/lib/utils/constants';
import { BOARD_CARD_NO_DRAG_CLASS } from '~/work_items/board/constants';
import { SESSION_AWAITING_INPUT_GROUP } from 'ee/ai/shared/widgets/constants';
import { eventHub, SHOW_SESSION, requestScrollToSessions } from 'ee/ai/events/panel';
import AgentStatusIcon from 'ee/ai/shared/widgets/agent_status_icon.vue';

// The `!` modifiers are needed to override GlButton's own colour, radius and padding rules.
const AWAITING_INPUT_PILL_CLASSES =
  '!gl-rounded-pill !gl-px-3 !gl-border-feedback-warning !gl-bg-status-warning !gl-text-status-warning';

export default {
  name: 'WorkItemCardAiSessionStatus',
  noDragClass: BOARD_CARD_NO_DRAG_CLASS,
  components: {
    AgentStatusIcon,
    GlButton,
    GlIcon,
    GlPopover,
  },
  props: {
    session: {
      type: Object,
      required: true,
    },
  },
  emits: ['view-all-sessions'],
  data() {
    return {
      badgeId: uniqueId('work-item-ai-session-badge-'),
    };
  },
  computed: {
    sessionNumericId() {
      return getIdFromGraphQLId(this.session.id);
    },
    isAwaitingInput() {
      return SESSION_AWAITING_INPUT_GROUP.statuses.includes(this.session.status);
    },
    iconVariant() {
      if (this.isAwaitingInput) return 'warning';
      return this.session.status === 'RUNNING' ? 'info' : 'subtle';
    },
    badgeClasses() {
      return this.isAwaitingInput ? AWAITING_INPUT_PILL_CLASSES : null;
    },
    badgeAriaLabel() {
      const base = sprintf(
        s__('DuoAgentPlatform|Duo agent session: %{status}. Activate to view.'),
        {
          status: this.session.humanStatus,
        },
      );
      if (this.isAwaitingInput) {
        return sprintf(s__('DuoAgentPlatform|%{base} Attention required.'), { base });
      }
      return base;
    },
  },
  methods: {
    hidePopover() {
      this.$root.$emit(BV_HIDE_POPOVER, this.badgeId);
    },
    closePopover() {
      this.hidePopover();
      this.$refs.trigger?.$el?.focus();
    },
    focusFirstActionInPopover(event) {
      event?.relatedTarget?.querySelector('button:not([disabled])')?.focus();
    },
    showSession() {
      eventHub.$emit(SHOW_SESSION, { id: this.sessionNumericId });
      this.hidePopover();
    },
    viewAllSessions() {
      requestScrollToSessions();
      this.$emit('view-all-sessions');
      this.hidePopover();
    },
  },
};
</script>

<template>
  <div
    class="gl-relative gl-z-1 gl-inline-flex"
    :class="$options.noDragClass"
    data-testid="work-item-ai-session-status"
  >
    <gl-button
      :id="badgeId"
      ref="trigger"
      category="tertiary"
      size="small"
      :aria-label="badgeAriaLabel"
      :class="badgeClasses"
      data-testid="session-badge-button"
      @keydown.esc="closePopover"
    >
      <gl-icon name="session-ai" :size="12" :variant="iconVariant" />
    </gl-button>

    <gl-popover
      :target="badgeId"
      triggers="click blur"
      placement="bottom"
      data-testid="session-badge-popover"
      @shown="focusFirstActionInPopover"
    >
      <template #title>
        <div class="gl-flex gl-items-center gl-gap-2">
          <gl-icon name="session-ai" :size="16" />
          <span>{{ s__('DuoAgentPlatform|Latest agent session') }}</span>
        </div>
      </template>

      <div @keydown.esc="closePopover">
        <div class="gl-flex gl-items-center gl-gap-2 gl-pb-2" data-testid="popover-session-row">
          <agent-status-icon :status="session.status" class="gl-mx-1 gl-shrink-0" />
          <gl-button
            v-if="session.canViewSession"
            variant="link"
            class="gl-text-sm gl-font-bold"
            data-testid="popover-session-link"
            @click="showSession"
          >
            #{{ sessionNumericId }}
          </gl-button>
          <span v-else class="gl-text-sm gl-font-bold" data-testid="popover-session-id">
            #{{ sessionNumericId }}
          </span>
          <span class="gl-text-sm" data-testid="popover-session-status">
            {{ session.humanStatus }}
          </span>
        </div>

        <div class="gl-border-t gl-mt-2 gl-pt-2 gl-text-sm">
          <gl-button
            variant="link"
            class="gl-text-sm"
            data-testid="popover-view-all-link"
            @click.prevent="viewAllSessions"
          >
            {{ s__('DuoAgentPlatform|View all sessions') }}
          </gl-button>
        </div>
      </div>
    </gl-popover>
  </div>
</template>
