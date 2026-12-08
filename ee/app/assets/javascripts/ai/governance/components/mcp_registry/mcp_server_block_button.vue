<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { s__ } from '~/locale';
import { mcpServerScope } from '../../utils';
import setMcpServerBlockMutation from '../../graphql/mutations/set_mcp_server_block.mutation.graphql';

// AiCatalogMcpServerBlockStatus GraphQL enum values.
const STATUS_ACTIVE = 'ACTIVE';
const STATUS_BLOCKED_BY_ANCESTOR = 'BLOCKED_BY_ANCESTOR';

// Blocks or allows one MCP server here. Used by the MCP registry and the dashboard side panel.
export default {
  name: 'McpServerBlockButton',
  components: {
    GlButton,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  inject: {
    groupFullPath: { default: '' },
    projectFullPath: { default: '' },
  },
  props: {
    server: {
      type: Object,
      required: true,
    },
    size: {
      type: String,
      required: false,
      default: 'small',
    },
    // The side panel names the action in full, as "Block server".
    blockText: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['toggle', 'error'],
  data() {
    return {
      loading: false,
    };
  },
  computed: {
    isBlocked() {
      return this.server.blockStatus !== STATUS_ACTIVE;
    },
    isInherited() {
      return this.server.blockStatus === STATUS_BLOCKED_BY_ANCESTOR;
    },
  },
  methods: {
    async toggleBlock() {
      this.$emit('toggle');
      this.loading = true;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: setMcpServerBlockMutation,
          variables: {
            id: this.server.id,
            ...mcpServerScope(this.groupFullPath, this.projectFullPath),
            blocked: !this.isBlocked,
          },
        });

        if (data?.aiCatalogMcpServerSetBlock?.errors?.length) {
          this.$emit('error');
        }
      } catch {
        this.$emit('error');
      } finally {
        this.loading = false;
      }
    },
  },
  i18n: {
    allow: s__('AiGovernance|Allow'),
  },
};
</script>

<template>
  <span
    v-if="isInherited"
    v-gl-tooltip="s__('AiGovernance|Blocked by a parent group and cannot be changed here.')"
    data-testid="mcp-server-inherited"
  >
    <gl-button :size="size" disabled>{{ $options.i18n.allow }}</gl-button>
  </span>
  <gl-button
    v-else
    :size="size"
    :variant="isBlocked ? 'default' : 'danger'"
    :loading="loading"
    data-testid="mcp-server-toggle-block"
    @click="toggleBlock"
  >
    {{ isBlocked ? $options.i18n.allow : blockText || s__('AiGovernance|Block') }}
  </gl-button>
</template>
