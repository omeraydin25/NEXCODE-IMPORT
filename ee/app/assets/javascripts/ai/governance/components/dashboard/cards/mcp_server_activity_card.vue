<script>
import { uniqueId } from 'lodash-es';
import { GlBadge, GlButton, GlIcon, GlPopover, GlTableLite } from '@gitlab/ui';
import { InternalEvents } from '~/tracking';
import { __, s__ } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import getMcpServersQuery from 'ee/ai/governance/graphql/queries/get_mcp_servers.query.graphql';
import { mcpServerScope } from 'ee/ai/governance/utils';
import { PANEL_VIEW_MCP_SERVER } from '../../side_panel/constants';
import DashboardListCard from './dashboard_list_card.vue';

const LIMIT = 5;

// AiCatalogMcpServerBlockStatus GraphQL enum value for an allowed server; any
// other value (BLOCKED / BLOCKED_BY_ANCESTOR) means the server is blocked.
const STATUS_ACTIVE = 'ACTIVE';

// The governance page tab, as `permittedTabs` names it.
const MCP_REGISTRY_TAB = 'mcp-registry';

// MCP servers are tools, not agents, so there is no agent class to segment
// them by. The card deliberately ignores the dashboard agent-class filter.
export default {
  name: 'McpServerActivityCard',
  components: {
    DashboardListCard,
    GlBadge,
    GlButton,
    GlIcon,
    GlPopover,
    GlTableLite,
  },
  mixins: [InternalEvents.mixin()],
  inject: {
    aiGovernanceGaLayout: { default: false },
    groupFullPath: { default: '' },
    projectFullPath: { default: '' },
    openGovernancePanel: { default: null },
    permittedTabs: { default: () => [] },
  },
  apollo: {
    mcpServers: {
      query: getMcpServersQuery,
      variables() {
        return { ...mcpServerScope(this.groupFullPath, this.projectFullPath), first: LIMIT };
      },
      update(data) {
        this.hasError = false;
        return data.aiCatalogMcpServers?.nodes || [];
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      rowHintId: uniqueId('mcp-server-row-hint-'),
      mcpServers: [],
      hasError: false,
    };
  },
  computed: {
    loading() {
      return this.$apollo.queries.mcpServers.loading;
    },
    servers() {
      return (this.mcpServers || []).map((server) => {
        const authorized = server.blockStatus === STATUS_ACTIVE;

        return {
          id: server.id,
          name: server.name,
          description: server.description || '',
          descriptionId: `mcp-server-description-${getIdFromGraphQLId(server.id)}`,
          statusText: authorized ? s__('AiGovernance|Active') : s__('AiGovernance|Blocked'),
          statusVariant: authorized ? 'success' : 'danger',
          blocked: !authorized,
        };
      });
    },
    // Blocking needs the MCP registry tab's permissions, and that tab is the panel's full page.
    canOpenServers() {
      return Boolean(this.openGovernancePanel) && this.permittedTabs.includes(MCP_REGISTRY_TAB);
    },
    isEmpty() {
      return !this.loading && !this.hasError && this.servers.length === 0;
    },
    errorText() {
      return this.hasError ? s__('AiGovernance|Failed to load MCP servers.') : '';
    },
  },
  methods: {
    openServer(server) {
      this.openGovernancePanel(PANEL_VIEW_MCP_SERVER, { serverId: server.id, title: server.name });
    },
    onRowClicked(item) {
      this.trackEvent('click_card_link_on_ai_governance_dashboard', {
        label: 'mcp_servers',
        property: 'row',
      });
      this.openServer(item);
    },
  },
  viewAllHref: '?tab=mcp-registry',
  tableFields: [{ key: 'name', label: __('Name'), isRowHeader: true }],
};
</script>

<template>
  <dashboard-list-card
    :title="s__('AiGovernance|MCP servers')"
    :view-all-text="s__('AiGovernance|View all MCP servers in the MCP registry')"
    :view-all-href="$options.viewAllHref"
    :loading="loading"
    :error-text="errorText"
    :is-empty="isEmpty"
    :empty-text="s__('AiGovernance|No MCP servers found.')"
    :footnote="s__('AiGovernance|Shows the current registry, not filtered by date range.')"
    tracking-label="mcp_servers"
  >
    <template v-if="aiGovernanceGaLayout" #table>
      <gl-table-lite
        :items="servers"
        :fields="$options.tableFields"
        primary-key="id"
        fixed
        class="gl-mb-0"
        :hover="canOpenServers"
        :tbody-tr-class="{ 'gl-cursor-pointer': canOpenServers }"
        :tbody-tr-attr="canOpenServers ? { 'aria-describedby': rowHintId } : {}"
        data-testid="mcp-server-table"
        v-on="canOpenServers ? { 'row-clicked': onRowClicked } : {}"
      >
        <template #cell(name)="{ item }">
          <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
            <span
              class="gl-flex gl-h-6 gl-w-6 gl-shrink-0 gl-items-center gl-justify-center gl-rounded-base gl-bg-strong"
              data-testid="mcp-server-icon"
            >
              <gl-icon name="mcp" />
            </span>
            <gl-button
              v-if="canOpenServers"
              variant="link"
              class="gl-min-w-0 !gl-font-bold"
              tabindex="-1"
              data-testid="mcp-server-open"
              data-event-tracking="click_card_link_on_ai_governance_dashboard"
              data-event-label="mcp_servers"
              data-event-property="row"
              @click="openServer(item)"
            >
              <span class="gl-truncate">{{ item.name }}</span>
            </gl-button>
            <span v-else class="gl-truncate gl-font-bold">{{ item.name }}</span>
            <gl-badge
              v-if="item.blocked"
              variant="danger"
              icon="cancel"
              class="gl-shrink-0"
              data-testid="mcp-server-blocked-badge"
            >
              {{ item.statusText }}
            </gl-badge>
          </span>
        </template>
      </gl-table-lite>
      <span v-if="canOpenServers" :id="rowHintId" hidden>{{
        s__('AiGovernance|Opens the details')
      }}</span>
    </template>

    <li
      v-for="server in servers"
      :key="server.id"
      class="gl-border-b gl-flex gl-items-center gl-justify-between gl-gap-3 gl-border-section gl-p-4 last:gl-border-b-0"
      data-testid="mcp-server-row"
    >
      <span class="gl-flex gl-min-w-0 gl-flex-col">
        <gl-button
          v-if="canOpenServers"
          variant="link"
          class="gl-max-w-full gl-self-start !gl-font-bold"
          data-testid="mcp-server-open"
          data-event-tracking="click_card_link_on_ai_governance_dashboard"
          data-event-label="mcp_servers"
          data-event-property="row"
          @click="openServer(server)"
        >
          <span class="gl-truncate">{{ server.name }}</span>
        </gl-button>
        <span v-else class="gl-truncate gl-font-bold">{{ server.name }}</span>
        <template v-if="server.description">
          <span
            :id="server.descriptionId"
            tabindex="0"
            class="gl-truncate gl-text-sm gl-text-subtle"
            data-testid="mcp-server-description"
          >
            {{ server.description }}
          </span>
          <gl-popover
            :target="server.descriptionId"
            :title="server.name"
            data-testid="mcp-server-description-popover"
          >
            {{ server.description }}
          </gl-popover>
        </template>
      </span>
      <gl-badge :variant="server.statusVariant" data-testid="mcp-server-status-badge">
        {{ server.statusText }}
      </gl-badge>
    </li>
  </dashboard-list-card>
</template>
