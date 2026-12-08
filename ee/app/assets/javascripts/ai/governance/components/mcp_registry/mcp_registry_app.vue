<script>
import {
  GlAlert,
  GlBadge,
  GlKeysetPagination,
  GlLink,
  GlLoadingIcon,
  GlTable,
  GlTruncate,
  GlTruncateText,
} from '@gitlab/ui';
import { isAbsolute } from '~/lib/utils/url_utility';
import { s__ } from '~/locale';
import getMcpServersQuery from '../../graphql/queries/get_mcp_servers.query.graphql';
import { mcpServerScope } from '../../utils';
import McpServerBlockButton from './mcp_server_block_button.vue';

const DEFAULT_PAGE_SIZE = 20;

// AiCatalogMcpServerBlockStatus GraphQL enum value for an allowed server.
const STATUS_ACTIVE = 'ACTIVE';

export default {
  name: 'McpRegistryApp',
  components: {
    GlAlert,
    GlBadge,
    GlKeysetPagination,
    GlLink,
    GlLoadingIcon,
    GlTable,
    GlTruncate,
    GlTruncateText,
    McpServerBlockButton,
  },
  inject: {
    groupFullPath: { default: '' },
    projectFullPath: { default: '' },
  },
  apollo: {
    mcpServers: {
      query: getMcpServersQuery,
      variables() {
        return this.queryVariables;
      },
      update(data) {
        return data.aiCatalogMcpServers;
      },
      result({ data }) {
        if (data) {
          this.hasError = false;
        }
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      mcpServers: null,
      after: null,
      before: null,
      hasError: false,
      mutationError: false,
    };
  },
  computed: {
    scopeVariables() {
      return mcpServerScope(this.groupFullPath, this.projectFullPath);
    },
    queryVariables() {
      return {
        ...this.scopeVariables,
        last: this.before ? DEFAULT_PAGE_SIZE : null,
        first: this.before ? null : DEFAULT_PAGE_SIZE,
        after: this.after,
        before: this.before,
      };
    },
    isLoading() {
      return this.$apollo.queries.mcpServers.loading;
    },
    items() {
      return this.mcpServers?.nodes || [];
    },
    pageInfo() {
      return this.mcpServers?.pageInfo || {};
    },
  },
  methods: {
    isBlocked(item) {
      return item.blockStatus !== STATUS_ACTIVE;
    },
    // The backend already restricts MCP server URLs to http/https (addressable_url validator); this
    // guards the href too so only http(s) links render, stripping any unsafe scheme as defense-in-depth.
    safeUrl(url) {
      return isAbsolute(url) ? url : '';
    },
    handleNext(endCursor) {
      this.after = endCursor;
      this.before = null;
    },
    handlePrev(startCursor) {
      this.before = startCursor;
      this.after = null;
    },
  },
  fields: [
    {
      key: 'name',
      label: s__('AiGovernance|MCP server'),
      thClass: 'gl-w-9/12',
    },
    {
      key: 'type',
      label: s__('AiGovernance|Type'),
      thClass: 'gl-w-1/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'status',
      label: s__('AiGovernance|Status'),
      thClass: 'gl-w-1/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'actions',
      label: '',
      thClass: 'gl-w-1/12',
      tdClass: 'gl-whitespace-nowrap gl-text-right gl-align-middle',
    },
  ],
  truncateTextToggleButtonProps: { class: '!gl-text-sm' },
};
</script>

<template>
  <div class="gl-mt-5">
    <gl-alert v-if="hasError" variant="danger" :dismissible="false" class="gl-mb-5">
      {{ s__('AiGovernance|Failed to load MCP servers.') }}
    </gl-alert>

    <gl-alert
      v-if="mutationError"
      variant="danger"
      class="gl-mb-5"
      data-testid="mcp-mutation-error"
      @dismiss="mutationError = false"
    >
      {{ s__('AiGovernance|Failed to update the MCP server. Try again.') }}
    </gl-alert>

    <gl-table
      :fields="$options.fields"
      :items="items"
      :busy="isLoading"
      show-empty
      stacked="md"
      class="gl-w-full"
      table-class="gl-table-fixed"
      :tbody-tr-attr="{ 'data-testid': 'mcp-server-row' }"
    >
      <template #table-busy>
        <gl-loading-icon size="lg" class="gl-my-5" />
      </template>

      <template #empty>
        <div class="gl-py-5 gl-text-center" data-testid="mcp-servers-empty">
          {{ s__('AiGovernance|No MCP servers found.') }}
        </div>
      </template>

      <template #cell(name)="{ item }">
        <div class="gl-flex gl-flex-col gl-gap-1">
          <gl-truncate
            :text="item.name"
            class="gl-font-bold"
            with-tooltip
            data-testid="mcp-server-name"
          />
          <gl-truncate-text
            v-if="item.description"
            :lines="2"
            :mobile-lines="2"
            :show-more-text="__('Show more')"
            :show-less-text="__('Show less')"
            :toggle-button-props="$options.truncateTextToggleButtonProps"
          >
            <span
              class="gl-whitespace-normal gl-text-sm gl-text-subtle"
              data-testid="mcp-server-description"
              >{{ item.description }}</span
            >
          </gl-truncate-text>
          <span v-else class="gl-text-sm gl-text-subtle" data-testid="mcp-server-description">
            {{ s__('AiGovernance|None') }}
          </span>
          <gl-link
            :href="safeUrl(item.url)"
            class="gl-min-w-0 gl-font-monospace"
            data-testid="mcp-server-url"
          >
            <gl-truncate :text="item.url" position="middle" with-tooltip />
          </gl-link>
        </div>
      </template>

      <template #cell(type)>
        <gl-badge variant="warning" data-testid="mcp-server-type">
          {{ s__('AiGovernance|External') }}
        </gl-badge>
      </template>

      <template #cell(status)="{ item }">
        <gl-badge :variant="isBlocked(item) ? 'danger' : 'success'" data-testid="mcp-server-status">
          {{ isBlocked(item) ? s__('AiGovernance|Blocked') : s__('AiGovernance|Active') }}
        </gl-badge>
      </template>

      <template #cell(actions)="{ item }">
        <mcp-server-block-button
          :server="item"
          @toggle="mutationError = false"
          @error="mutationError = true"
        />
      </template>
    </gl-table>

    <div
      v-if="pageInfo.hasNextPage || pageInfo.hasPreviousPage"
      class="gl-mt-5 gl-flex gl-justify-center"
    >
      <gl-keyset-pagination v-bind="pageInfo" @prev="handlePrev" @next="handleNext" />
    </div>
  </div>
</template>
