<script>
import { GlAlert, GlAttributeList, GlBadge, GlLink, GlLoadingIcon } from '@gitlab/ui';
import { isAbsolute } from '~/lib/utils/url_utility';
import { s__ } from '~/locale';
import getMcpServerQuery from '../../graphql/queries/get_mcp_server.query.graphql';
import { mcpServerScope } from '../../utils';
import McpServerBlockButton from '../mcp_registry/mcp_server_block_button.vue';

// AiCatalogMcpServerBlockStatus GraphQL enum value for an allowed server.
const STATUS_ACTIVE = 'ACTIVE';

// The AI Catalog's own labels for these enums, as on its MCP server form.
const TRANSPORT_LABELS = { HTTP: s__('AICatalog|HTTP') };
const AUTH_TYPE_LABELS = {
  OAUTH: s__('AICatalog|OAuth'),
  NO_AUTH: s__('AICatalog|No authentication'),
};

// One MCP server in the side panel: its status, the Block button, and what we know about it.
export default {
  name: 'McpServerPanelView',
  components: {
    GlAlert,
    GlAttributeList,
    GlBadge,
    GlLink,
    GlLoadingIcon,
    McpServerBlockButton,
  },
  inject: {
    groupFullPath: { default: '' },
    projectFullPath: { default: '' },
  },
  props: {
    serverId: {
      type: String,
      required: true,
    },
  },
  apollo: {
    server: {
      query: getMcpServerQuery,
      variables() {
        return { id: this.serverId, ...mcpServerScope(this.groupFullPath, this.projectFullPath) };
      },
      update(data) {
        return data.aiCatalogMcpServer;
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      server: null,
      hasError: false,
      mutationError: false,
    };
  },
  computed: {
    isBlocked() {
      return this.server.blockStatus !== STATUS_ACTIVE;
    },
    // Only http(s) links render, as in the MCP registry.
    url() {
      return isAbsolute(this.server.url) ? this.server.url : '';
    },
    detailItems() {
      return [
        {
          type: 'description',
          icon: 'text-description',
          label: s__('AiGovernance|Description'),
          text: this.server.description || s__('AiGovernance|None'),
        },
        {
          type: 'url',
          icon: 'connected',
          label: s__('AiGovernance|Connection'),
          text: this.server.url || '',
        },
        {
          type: 'transport',
          icon: 'api',
          label: s__('AICatalog|Transport protocol'),
          text: TRANSPORT_LABELS[this.server.transport] || this.server.transport || '',
        },
        {
          type: 'auth',
          icon: 'lock',
          label: s__('AICatalog|Authentication method'),
          text: AUTH_TYPE_LABELS[this.server.authType] || this.server.authType || '',
        },
      ];
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-5" data-testid="mcp-server-panel-view">
    <gl-loading-icon v-if="$apollo.queries.server.loading && !server" size="lg" class="gl-my-5" />

    <gl-alert v-else-if="hasError || !server" variant="danger" :dismissible="false">
      {{ s__('AiGovernance|Failed to load the MCP server.') }}
    </gl-alert>

    <template v-else>
      <gl-alert
        v-if="mutationError"
        variant="danger"
        data-testid="mcp-mutation-error"
        @dismiss="mutationError = false"
      >
        {{ s__('AiGovernance|Failed to update the MCP server. Try again.') }}
      </gl-alert>

      <div class="gl-flex gl-items-center gl-justify-between gl-gap-3">
        <gl-badge :variant="isBlocked ? 'danger' : 'success'" data-testid="mcp-server-status">
          {{ isBlocked ? s__('AiGovernance|Blocked') : s__('AiGovernance|Active') }}
        </gl-badge>
        <mcp-server-block-button
          :server="server"
          :block-text="s__('AiGovernance|Block server')"
          size="medium"
          @toggle="mutationError = false"
          @error="mutationError = true"
        />
      </div>

      <gl-attribute-list layout="vertical" :items="detailItems">
        <template #description="{ item }">
          <gl-link
            v-if="item.type === 'url' && url"
            :href="url"
            class="gl-break-all gl-font-monospace"
            data-testid="mcp-server-url"
          >
            {{ url }}
          </gl-link>
          <span v-else class="gl-break-words">{{ item.text }}</span>
        </template>
      </gl-attribute-list>
    </template>
  </div>
</template>
