<script>
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { humanize } from '~/lib/utils/text_utility';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import FocusCarousel from '~/vue_shared/components/focus_carousel/focus_carousel.vue';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import { getChatPanelConfig } from 'ee/ai/utils/chat_panel_config';
import { NEEDS_DECISION_EXCLUDED_SOURCE_TYPES } from 'ee/ai/duo_agents_platform/constants';
import {
  formatAgentDefinition,
  formatAgentStatus,
  getAgentStatusIconVariant,
  getSessionRetentionCutoff,
} from 'ee/ai/duo_agents_platform/utils';
import duoHomeSessionsNeedingYouQuery from '../graphql/queries/duo_home_sessions_needing_you.query.graphql';

const REFETCH_STALENESS_MS = 30000;

// Archived sessions have no transcript left to open.
const usableNodes = (connection) =>
  (connection?.nodes || []).filter((node) => node && !node.archived);

export default {
  name: 'DuoHomeSessions',
  components: {
    FocusCarousel,
  },
  emits: ['sessions-unavailable', 'sessions-available', 'sessions-count'],
  data() {
    return {
      sessions: [],
      loaded: false,
      lastFetchedAt: 0,
      suppressNextRefetch: false,
      // Read once in created(): the config cache is not reactive.
      panelAvailable: false,
    };
  },
  apollo: {
    sessions: {
      query: duoHomeSessionsNeedingYouQuery,
      // The Duo panel inbox's "Needs a decision" rule: interactive CLI and IDE sessions
      // wait in INPUT_REQUIRED between turns, and sessions past retention are gone.
      variables() {
        return {
          excludeSourceTypes: NEEDS_DECISION_EXCLUDED_SOURCE_TYPES,
          updatedAfter: getSessionRetentionCutoff(),
        };
      },
      context: {
        featureCategory: 'duo_agent_platform',
      },
      // Keep partial data: one errored row must not drop the whole feed.
      errorPolicy: 'all',
      update(data) {
        return usableNodes(data?.duoWorkflowWorkflows).map((node) => this.normalizeSession(node));
      },
      result({ data }) {
        // An empty list is a real state; only a missing connection means unavailable.
        if (data?.duoWorkflowWorkflows) {
          this.loaded = true;
          this.lastFetchedAt = Date.now();
          this.$emit('sessions-available');
          this.$emit('sessions-count', usableNodes(data.duoWorkflowWorkflows).length);
        }
      },
      error(error) {
        Sentry.captureException(error);
        // With errorPolicy 'all' this fires before result() on partial errors; decide next tick.
        this.$nextTick(() => {
          if (!this.loaded) this.$emit('sessions-unavailable');
        });
      },
    },
  },
  computed: {
    loading() {
      return this.$apollo.queries.sessions.loading && !this.loaded;
    },
  },
  created() {
    const config = getChatPanelConfig();
    this.panelAvailable = Boolean(config && !config.shouldShowBlockedState);
  },
  mounted() {
    // No polling: refetch only when a session opens in the panel or the tab regains focus.
    eventHub.$on(SHOW_SESSION, this.refetchSessions);
    document.addEventListener('visibilitychange', this.onVisibilityChange);
  },
  beforeUnmount() {
    eventHub.$off(SHOW_SESSION, this.refetchSessions);
    document.removeEventListener('visibilitychange', this.onVisibilityChange);
  },
  methods: {
    normalizeSession(node) {
      const badge = getAgentStatusIconVariant(node.status);
      const href = node.webPath || null;

      return {
        id: node.id,
        // A card needs a heading; platform rows may have an empty title.
        title: node.title?.trim() ? node.title : formatAgentDefinition(node.workflowDefinition),
        timestamp: node.updatedAt,
        meta: [
          node.project?.name,
          node.agentName || (node.workflowDefinition ? humanize(node.workflowDefinition) : null),
        ].filter(Boolean),
        summary: node.summary || node.goal || null,
        status: {
          text: formatAgentStatus(node.humanStatus),
          // GlBadge has no subtle variant; AgentStatusBadge maps it the same way.
          variant: badge.variant === 'subtle' ? 'neutral' : badge.variant,
          icon: badge.icon,
        },
        href,
        actionable: !href && this.panelAvailable,
      };
    },
    refetchSessions() {
      // Skip the echo of this adapter's own SHOW_SESSION emit.
      if (this.suppressNextRefetch) {
        this.suppressNextRefetch = false;
        return;
      }
      this.$apollo.queries.sessions.refetch().catch(() => {});
    },
    onVisibilityChange() {
      const isStale = Date.now() - this.lastFetchedAt > REFETCH_STALENESS_MS;
      if (!document.hidden && isStale) this.refetchSessions();
    },
    onOpen(item) {
      const id = getIdFromGraphQLId(item.id);
      if (!id) return;

      this.suppressNextRefetch = true;
      eventHub.$emit(SHOW_SESSION, { id });
    },
  },
};
</script>

<template>
  <focus-carousel
    v-if="loaded || loading"
    :items="sessions"
    :loading="loading"
    :region-label="s__('DuoHome|GitLab Duo sessions that need you')"
    :empty-state-text="s__('DuoHome|All caught up. Nothing needs you right now.')"
    :action-label="s__('DuoHome|Open session')"
    :heading-level="2"
    action-icon="tanuki"
    @open="onOpen"
  />
</template>
