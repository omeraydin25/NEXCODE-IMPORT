<script>
import { GlIcon, GlLink } from '@gitlab/ui';
import { s__, n__ } from '~/locale';
import { convertToGraphQLId, getIdFromGraphQLId } from '~/graphql_shared/utils';
import { TYPENAME_GROUP, TYPENAME_PROJECT } from '~/graphql_shared/constants';
import { joinPaths } from '~/lib/utils/url_utility';
import getDashboardConfiguredAgentsQuery from 'ee/ai/governance/graphql/queries/get_dashboard_configured_agents.query.graphql';
import getConnectedAgentsQuery from 'ee/ai/governance/graphql/queries/get_connected_agents.query.graphql';
import {
  AGENT_CLASS_ALL,
  AGENT_CLASS_INTERNAL_DAP,
  AGENT_CLASS_EXTERNAL,
  TIMEFRAME_LAST_THIRTY_DAYS,
} from 'ee/ai/governance/constants';
import {
  agentLogo,
  agentLogoClass,
  auditEventsFilters,
  auditEventsHref,
  formatAgentType,
} from 'ee/ai/governance/utils';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { PANEL_VIEW_AUDIT_EVENTS } from '../../side_panel/constants';
import DashboardListCard from './dashboard_list_card.vue';

// Show the top agents by usage. The backend sorts and limits (#619188), so we
// request the display count directly, already ordered by 30-day usage.
const DISPLAY_LIMIT = 5;
const USAGE_SORT = 'USAGE_COUNT_DESC';
const AGENT_ITEM_TYPE = 'AGENT';

export default {
  name: 'AgentInventoryCard',
  components: {
    DashboardListCard,
    GlIcon,
    GlLink,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: {
    groupId: { default: null },
    projectId: { default: null },
    groupFullPath: { default: null },
    projectFullPath: { default: null },
    openGovernancePanel: { default: null },
  },
  props: {
    agentClass: {
      type: String,
      required: false,
      default: AGENT_CLASS_ALL,
    },
  },
  apollo: {
    // Catalog items are Duo Agent Platform agents by definition, so the
    // catalog has no agent-class argument and is skipped for Connected.
    configuredItems: {
      query: getDashboardConfiguredAgentsQuery,
      variables() {
        const base = {
          itemTypes: [AGENT_ITEM_TYPE],
          first: DISPLAY_LIMIT,
          sort: USAGE_SORT,
          // Match the "View all agents" page so foundational (GitLab-maintained)
          // agents show alongside the group's own agents.
          includeFoundationalConsumers: true,
        };

        return this.isProjectMode
          ? { ...base, projectId: convertToGraphQLId(TYPENAME_PROJECT, this.projectId) }
          : { ...base, groupId: convertToGraphQLId(TYPENAME_GROUP, this.groupId) };
      },
      skip() {
        return this.agentClass === AGENT_CLASS_EXTERNAL;
      },
      update(data) {
        this.hasError = false;
        return data.aiCatalogConfiguredItems?.nodes || [];
      },
      error() {
        this.hasError = true;
      },
    },
    // Connected (external) agents never appear in the catalog, so they come
    // from the metrics registry instead. It returns [] for INTERNAL_DAP.
    connectedAgents: {
      query: getConnectedAgentsQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          limit: DISPLAY_LIMIT,
          agentClass: this.agentClass,
        };
      },
      skip() {
        return this.agentClass === AGENT_CLASS_INTERNAL_DAP;
      },
      update(data) {
        this.hasError = false;
        return (data.project ?? data.group)?.aiGovernanceMetrics?.connectedAgents || [];
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      configuredItems: [],
      connectedAgents: [],
      hasError: false,
    };
  },
  computed: {
    // Audit events filters by agent only on the sessions API and behind its flag.
    agentFilterEnabled() {
      return Boolean(
        this.glFeatures.aiGovernanceSessionsApi && this.glFeatures.aiGovernanceAuditEventsFilters,
      );
    },
    isProjectMode() {
      // Base this on projectId, since that is what the query variables use to
      // build the ProjectID; keeps the mode decision and the query consistent.
      return Boolean(this.projectId);
    },
    loading() {
      return (
        this.$apollo.queries.configuredItems.loading || this.$apollo.queries.connectedAgents.loading
      );
    },
    catalogRows() {
      // Already ordered by usage and limited by the backend; render as-is.
      return (this.configuredItems || [])
        .filter((node) => node.item)
        .map((node) => ({
          id: node.id,
          icon: 'tanuki-ai',
          name: node.item.name,
          href: joinPaths(this.viewAllHref, String(getIdFromGraphQLId(node.item.id))),
          // Project disambiguates same-named agents across projects; fall back
          // to the description when a project is not available.
          subtitle: node.item.project?.nameWithNamespace || node.item.description || '',
        }));
    },
    // The card ranks agents on the last 30 days, so the sessions they open cover the same window.
    connectedRows() {
      return (this.connectedAgents || []).map((node) => {
        const filters = { agentClass: AGENT_CLASS_EXTERNAL, agentType: node.agentType };

        return {
          id: `connected-${node.agentType}`,
          icon: 'connected',
          logo: agentLogo(node.agentType),
          logoClass: agentLogoClass(node.agentType),
          name: formatAgentType(node.agentType),
          filters: this.agentFilterEnabled
            ? auditEventsFilters(TIMEFRAME_LAST_THIRTY_DAYS, filters)
            : null,
          href: this.agentFilterEnabled
            ? auditEventsHref(TIMEFRAME_LAST_THIRTY_DAYS, filters)
            : null,
          subtitle: [
            n__('AiGovernance|%d machine', 'AiGovernance|%d machines', node.activeCount),
            n__('AiGovernance|%d user', 'AiGovernance|%d users', node.userCount),
          ].join(' · '),
        };
      });
    },
    // Reading off the computed rows rather than the raw query results keeps a
    // skipped query's stale data out of the card after the class changes.
    agents() {
      if (this.agentClass === AGENT_CLASS_INTERNAL_DAP) {
        return this.catalogRows.slice(0, DISPLAY_LIMIT);
      }

      if (this.agentClass === AGENT_CLASS_EXTERNAL) {
        return this.connectedRows.slice(0, DISPLAY_LIMIT);
      }

      // There are only ever a handful of connected agent types, so listing
      // them first still leaves room for the catalog agents.
      return [...this.connectedRows, ...this.catalogRows].slice(0, DISPLAY_LIMIT);
    },
    isEmpty() {
      return !this.loading && !this.hasError && this.agents.length === 0;
    },
    errorText() {
      return this.hasError ? s__('AiGovernance|Failed to load agent inventory.') : '';
    },
    viewAllHref() {
      const namespacePath = this.isProjectMode
        ? this.projectFullPath
        : joinPaths('groups', this.groupFullPath);

      return joinPaths('/', namespacePath, '-', 'automate', 'agents');
    },
  },
  methods: {
    // A connected agent opens its sessions in the panel. Catalog agents keep their agent page
    // link, and a modified click keeps the link so the Audit events tab can open in a new tab.
    openAgent(event, agent) {
      if (
        !agent.filters ||
        !this.openGovernancePanel ||
        event.metaKey ||
        event.ctrlKey ||
        event.shiftKey
      ) {
        return;
      }

      event.preventDefault();
      this.openGovernancePanel(PANEL_VIEW_AUDIT_EVENTS, {
        filters: agent.filters,
        title: agent.name,
      });
    },
  },
  // Only linked rows carry these; without the agent filter a connected agent row is plain text.
  rowTrackingAttrs: {
    'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
    'data-event-label': 'agent_inventory',
    'data-event-property': 'row',
  },
};
</script>

<template>
  <dashboard-list-card
    :title="s__('AiGovernance|Most used agents')"
    :view-all-text="s__('AiGovernance|View all agents')"
    :view-all-href="viewAllHref"
    :loading="loading"
    :error-text="errorText"
    :is-empty="isEmpty"
    :empty-text="s__('AiGovernance|No agents configured yet.')"
    :footnote="s__('AiGovernance|Usage rankings are always based on the last 30 days.')"
    tracking-label="agent_inventory"
  >
    <li
      v-for="agent in agents"
      :key="agent.id"
      class="gl-border-b gl-border-section last:gl-border-b-0"
      data-testid="agent-inventory-row"
    >
      <component
        :is="agent.href ? 'gl-link' : 'div'"
        v-bind="agent.href ? $options.rowTrackingAttrs : {}"
        :href="agent.href"
        class="gl-flex gl-items-center gl-justify-between gl-gap-3 gl-p-4 gl-text-default"
        :class="{ 'hover:gl-bg-strong hover:gl-no-underline': agent.href }"
        @click="openAgent($event, agent)"
      >
        <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
          <img
            v-if="agent.logo"
            :src="agent.logo"
            :class="agent.logoClass"
            :alt="''"
            width="16"
            height="16"
            class="gl-shrink-0 gl-object-contain"
            data-testid="agent-logo"
          />
          <gl-icon v-else :name="agent.icon" class="gl-shrink-0 gl-text-subtle" />
          <span class="gl-min-w-0">
            <span class="gl-block gl-truncate gl-font-bold" data-testid="agent-name">{{
              agent.name
            }}</span>
            <span class="gl-block gl-truncate gl-text-sm gl-text-subtle">{{ agent.subtitle }}</span>
          </span>
        </span>
        <gl-icon v-if="agent.href" name="chevron-right" class="gl-shrink-0 gl-text-subtle" />
      </component>
    </li>
  </dashboard-list-card>
</template>
