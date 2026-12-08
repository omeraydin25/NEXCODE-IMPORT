<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { __, n__, sprintf } from '~/locale';
import { highCountTrim } from '~/lib/utils/text_utility';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { pinia } from '~/pinia/instance';
import {
  DEFAULT_AGENT_PLATFORM_PAGINATION_VARIABLES,
  NEEDS_DECISION_EXCLUDED_SOURCE_TYPES,
} from 'ee/ai/duo_agents_platform/constants';
import { getSessionRetentionCutoff } from 'ee/ai/duo_agents_platform/utils';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';
import { eventHub, REFETCH_SESSIONS } from 'ee/ai/events/panel';
import sessionsDrawerAttentionCountQuery from '../graphql/queries/sessions_drawer_attention_count.query.graphql';
import { useSessionsDrawer } from '../stores/drawer';

const { first: PAGE_SIZE } = DEFAULT_AGENT_PLATFORM_PAGINATION_VARIABLES;

// The Duo panel's Sessions tab rule (ai_panel.vue showSessionsTab): Duo Agent
// Platform on for the page's namespace. No config: no Duo panel on this page.
const panelShowsInbox = (config) =>
  Boolean(
    config &&
    !config.shouldShowBlockedState &&
    !config.defaultProps?.isDuoDisabled &&
    config.defaultProps?.isDuoAgentPlatformEnabled,
  );

export default {
  name: 'SessionsDrawerLauncher',
  components: {
    GlButton,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin()],
  i18n: {
    title: __('Sessions'),
  },
  data() {
    return {
      attention: null,
      // Read once in created(): the config cache is not reactive.
      inboxAvailable: false,
    };
  },
  apollo: {
    attention: {
      query: sessionsDrawerAttentionCountQuery,
      context: { featureCategory: 'duo_agent_platform' },
      // The inbox's "Needs a decision" rule, so the count matches that tab.
      variables() {
        return {
          first: PAGE_SIZE,
          excludeSourceTypes: NEEDS_DECISION_EXCLUDED_SOURCE_TYPES,
          updatedAfter: getSessionRetentionCutoff(),
        };
      },
      skip() {
        return !this.enabled;
      },
      update(data) {
        return data?.duoWorkflowWorkflows ?? null;
      },
      // A count that cannot load is not worth an alert on every page; the
      // button stays usable without it.
      error() {},
    },
  },
  computed: {
    enabled() {
      return Boolean(this.glFeatures.sdlcSessionsDrawer) && this.inboxAvailable;
    },
    drawerOpen() {
      return useSessionsDrawer(pinia).open;
    },
    attentionCount() {
      return this.attention?.nodes?.length ?? 0;
    },
    // The connection has no count field, so a full page reads as "20+", the
    // way the inbox tabs do.
    formattedCount() {
      return this.attention?.pageInfo?.hasNextPage
        ? `${PAGE_SIZE}+`
        : highCountTrim(this.attentionCount);
    },
    showCount() {
      return this.attentionCount > 0;
    },
    label() {
      if (!this.showCount) return this.$options.i18n.title;

      return sprintf(
        n__(
          'SessionsDrawer|Sessions: %{count} session needs a decision',
          'SessionsDrawer|Sessions: %{count} sessions need a decision',
          this.attentionCount,
        ),
        { count: this.formattedCount },
      );
    },
  },
  watch: {
    drawerOpen(open) {
      if (!open) this.refetchCount();
    },
  },
  created() {
    this.inboxAvailable = panelShowsInbox(getChatPanelConfig());
  },
  mounted() {
    // Sent after a session is decided or retried anywhere on the page.
    eventHub.$on(REFETCH_SESSIONS, this.refetchCount);
  },
  beforeUnmount() {
    eventHub.$off(REFETCH_SESSIONS, this.refetchCount);
  },
  methods: {
    refetchCount() {
      // A failed refetch keeps the last count; the query's error hook does not
      // stop the promise from rejecting.
      if (this.enabled) this.$apollo.queries.attention.refetch().catch(() => {});
    },
    async openDrawer() {
      const { default: launchSessionsDrawer } = await import(
        /* webpackChunkName: 'sessionsDrawer' */ 'ee/sessions_drawer'
      );
      launchSessionsDrawer();
    },
  },
};
</script>

<template>
  <!-- GlButton decides icon-only layout from its slot once, at mount. The count
       is always rendered and the icon-only class set here, so the button stays
       one element and keeps focus, and the drawer's return focus, as it changes. -->
  <gl-button
    v-if="enabled"
    v-gl-tooltip.bottom="$options.i18n.title"
    :aria-label="label"
    category="tertiary"
    icon="session-ai"
    class="gl-self-center md:-gl-ml-3"
    :class="showCount ? '!gl-px-3' : 'btn-icon'"
    :button-text-classes="['!gl-overflow-visible']"
    data-testid="topbar-sessions-button"
    @click="openDrawer"
  >
    <span
      v-show="showCount"
      class="gl-text-sm gl-font-semibold"
      aria-hidden="true"
      data-testid="topbar-sessions-count"
    >
      {{ formattedCount }}
    </span>
  </gl-button>
</template>
