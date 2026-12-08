<script>
import { GlFilteredSearchSuggestion } from '@gitlab/ui';
import { createAlert } from '~/alert';
import { s__ } from '~/locale';
import BaseToken from '~/vue_shared/components/filtered_search_bar/tokens/base_token.vue';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import getAiGovernanceToolCallsQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls.query.graphql';
import { TIMEFRAME_LAST_THIRTY_DAYS } from 'ee/ai/governance/constants';

// Suggests the tool names the dashboard's Top tools card shows, over its widest window.
// The list is fetched once and filtered here, since the query takes no search term.
export default {
  name: 'ToolNameToken',
  components: {
    BaseToken,
    GlFilteredSearchSuggestion,
  },
  mixins: [glListenersMixin],
  inject: {
    groupFullPath: { default: null },
    projectFullPath: { default: null },
  },
  props: {
    active: {
      type: Boolean,
      required: true,
    },
    config: {
      type: Object,
      required: true,
    },
    value: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      allTools: null,
      searchTerm: '',
      loading: false,
    };
  },
  computed: {
    tools() {
      const term = this.searchTerm.toLowerCase();

      return (this.allTools || []).filter(
        ({ toolName, title }) =>
          !term || toolName.toLowerCase().includes(term) || title?.toLowerCase().includes(term),
      );
    },
  },
  methods: {
    getActiveTool(tools, data) {
      return tools.find(({ toolName }) => toolName === data);
    },
    toolIdentifier(tool) {
      return tool.toolName;
    },
    async fetchTools(searchTerm = '') {
      this.searchTerm = searchTerm;
      if (this.allTools) return;

      this.loading = true;

      try {
        const isProject = Boolean(this.projectFullPath);
        const { data } = await this.$apollo.query({
          query: getAiGovernanceToolCallsQuery,
          variables: {
            groupFullPath: this.groupFullPath || '',
            projectFullPath: this.projectFullPath || '',
            isProject,
            timeframe: TIMEFRAME_LAST_THIRTY_DAYS,
          },
        });
        const namespace = isProject ? data.project : data.group;

        this.allTools = namespace?.aiGovernanceToolCalls?.nodes || [];
      } catch {
        createAlert({ message: s__('AgentArtifacts|Failed to load tools.') });
      } finally {
        this.loading = false;
      }
    },
  },
};
</script>

<template>
  <base-token
    :active="active"
    :config="config"
    :value="value"
    :suggestions="tools"
    :suggestions-loading="loading"
    :get-active-token-value="getActiveTool"
    :value-identifier="toolIdentifier"
    v-bind="$attrs"
    @fetch-suggestions="fetchTools"
    v-on="glListeners()"
  >
    <template #view="{ viewTokenProps: { inputValue, activeTokenValue } }">
      {{ activeTokenValue ? activeTokenValue.title || activeTokenValue.toolName : inputValue }}
    </template>
    <template #suggestions-list="{ suggestions }">
      <gl-filtered-search-suggestion
        v-for="tool in suggestions"
        :key="tool.toolName"
        :value="tool.toolName"
      >
        {{ tool.title || tool.toolName }}
      </gl-filtered-search-suggestion>
    </template>
  </base-token>
</template>
