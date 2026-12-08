<script>
// eslint-disable-next-line no-restricted-imports
import { mapActions, mapState } from 'vuex';
import { uniqueId } from 'lodash-es';
import {
  GlAvatar,
  GlButton,
  GlTooltip,
  GlTooltipDirective,
  GlCollapsibleListbox,
  GlIcon,
} from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { agentAvatarEntityId } from 'ee/ai/shared/utils/agent_avatar_utils';
import { __ } from '~/locale';
import { ROUTE_TO_TAB } from 'ee/ai/duo_agents_platform/router/constants';
import {
  catalogAgentsFromResponse,
  getCatalogAgentsQuery,
  getFoundationalAgentsQuery,
  fetchMoreConfiguredAgents,
} from 'ee/ai/shared/utils/agent_catalog_utils';

export default {
  name: 'NewChatButton',
  components: {
    GlAvatar,
    GlIcon,
    GlButton,
    GlCollapsibleListbox,
    GlTooltip,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  i18n: {
    newLabel: __('New GitLab Duo Chat'),
  },
  props: {
    projectId: {
      type: String,
      required: false,
      default: null,
    },
    namespaceId: {
      type: String,
      required: false,
      default: null,
    },
    isChatDisabled: {
      type: Boolean,
      required: false,
      default: true,
    },
    chatDisabledTooltip: {
      type: String,
      required: false,
      default: null,
    },
    isAgentSelectEnabled: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['hide-tooltips', 'new-chat', 'new-chat-error'],
  apollo: {
    catalogAgents() {
      return {
        ...getCatalogAgentsQuery(this.catalogAgentsVariables),
        skip() {
          return !this.isAgentSelectEnabled;
        },
        // NOTE any update here should also be made to ee/app/assets/javascripts/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager.vue
        update: catalogAgentsFromResponse,
        result({ data }) {
          const pageInfo = data?.aiCatalogConfiguredItems?.pageInfo;
          if (pageInfo?.hasNextPage) {
            fetchMoreConfiguredAgents(this.$apollo.queries.catalogAgents, pageInfo);
          }
        },
        error: (error) => {
          this.$emit('new-chat-error', error);
          Sentry.captureException(error);
        },
      };
    },
    foundationalAgents() {
      return {
        ...getFoundationalAgentsQuery(this.foundationalAgentsVariables),
        skip() {
          return !this.isAgentSelectEnabled;
        },
        error: (error) => {
          this.$emit('new-chat-error', error);
          Sentry.captureException(error);
        },
      };
    },
  },
  data() {
    return {
      catalogAgents: [],
      foundationalAgents: [],
      searchTerm: '',
      isDropdownOpen: false,
      toggleId: uniqueId('ai-new-chat-toggle-'),
    };
  },
  computed: {
    ...mapState(['currentAgent']),
    activeTab() {
      return ROUTE_TO_TAB[this.$route?.name];
    },
    tooltipText() {
      return this.isChatDisabled ? this.chatDisabledTooltip : this.$options.i18n.newLabel;
    },
    agents() {
      return [...this.foundationalAgents, ...this.catalogAgents].map((agent) => ({
        ...agent,
        text: agent.name,
        value: agent.id,
      }));
    },
    selectedAgentValue() {
      const activeAgent = this.currentAgent || this.visibleAgents[0];
      return activeAgent?.id || null;
    },
    catalogAgentsVariables() {
      return {
        includeFoundationalConsumers: false,
        ...(this.projectId ? { projectId: this.projectId } : { groupId: this.namespaceId }),
      };
    },
    foundationalAgentsVariables() {
      return {
        projectId: this.projectId,
        namespaceId: this.namespaceId,
      };
    },
    visibleAgents() {
      return this.agents.filter((agent) => agent.selectableInChat !== false);
    },
    hasManyAgents() {
      return this.isAgentSelectEnabled && this.visibleAgents.length > 1;
    },
    dropdownItems() {
      const sanitizedSearchTerm = this.searchTerm.trim();

      return this.visibleAgents.filter(
        (agent) =>
          agent.text.toLowerCase().includes(sanitizedSearchTerm) ||
          agent.description.toLowerCase().includes(sanitizedSearchTerm),
      );
    },
  },
  agentAvatarEntityId,
  methods: {
    ...mapActions(['setCurrentAgent']),
    handleStartNewChat(agentId) {
      this.setCurrentAgent(this.getSelectedAgent(agentId));

      this.$emit('new-chat');
    },
    getSelectedAgent(agentId) {
      return this.visibleAgents?.find((agent) => agent.id === agentId);
    },
    onSearch(text) {
      this.searchTerm = text.toLowerCase();
    },
    onHidden() {
      this.isDropdownOpen = false;
      this.clearSearchInput();
    },
    clearSearchInput() {
      this.searchTerm = '';

      // FIXME: Expose a way for consumers of GlCollapsibleListbox to
      // clear its internal search input. https://gitlab.com/gitlab-org/gitlab/-/issues/583205
      this.$refs.customAgentSelector.$refs.searchBox?.clearInput();
    },
    onSelect(selectedArr) {
      let selected = this.selectedAgentValue;
      if (selectedArr.length) {
        // considering we're in the multiselect mode, we need only the new agent
        [selected] = selectedArr.filter((id) => id !== this.selectedAgentValue);
      }
      this.handleStartNewChat(selected);
      this.$refs.customAgentSelector?.close();
    },
  },
};
</script>

<template>
  <div v-if="hasManyAgents" class="gl-inline-flex" @pointerleave="$emit('hide-tooltips')">
    <gl-collapsible-listbox
      ref="customAgentSelector"
      :toggle-id="toggleId"
      :toggle-text="$options.i18n.newLabel"
      :toggle-class="{ 'gl-opacity-5': isChatDisabled }"
      :header-text="__('Choose an agent')"
      :selected="selectedAgentValue"
      :items="dropdownItems"
      data-testid="add-new-agent-toggle"
      category="primary"
      variant="default"
      size="small"
      icon="pencil-square"
      positioning-strategy="fixed"
      class="ai-nav-icon-agents"
      searchable
      fluid-width
      text-sr-only
      no-caret
      multiple
      @select="onSelect"
      @shown="isDropdownOpen = true"
      @hidden="onHidden"
      @search="onSearch"
    >
      <template #list-item="{ item }">
        <span class="gl-flex">
          <gl-avatar
            :size="24"
            :entity-id="$options.agentAvatarEntityId(item.id)"
            :entity-name="item.name"
            :src="item.avatarUrl"
            shape="circle"
          />
          <span class="gl-flex gl-w-31 gl-flex-col gl-pl-3">
            <span class="gl-mb-1 gl-inline-block gl-break-all gl-font-bold">
              {{ item.name }}
              <gl-icon
                v-if="item.foundational"
                v-gl-tooltip
                name="tanuki-verified"
                variant="subtle"
                :title="__('Created and maintained by GitLab')"
              />
            </span>
            <span
              v-gl-tooltip.bottom
              :title="item.description"
              class="gl-line-clamp-3 gl-text-sm gl-text-subtle"
              data-testid="new-agent-description"
            >
              {{ item.description }}
            </span>
          </span>
        </span>
      </template>
    </gl-collapsible-listbox>
    <gl-tooltip v-if="!isDropdownOpen" :target="toggleId" placement="left">
      {{ tooltipText }}
    </gl-tooltip>
  </div>
  <gl-button
    v-else
    v-gl-tooltip.left
    icon="pencil-square"
    size="small"
    :class="{ 'gl-opacity-5': isChatDisabled }"
    :selected="activeTab === 'new'"
    category="primary"
    variant="default"
    :aria-label="$options.i18n.newLabel"
    :title="tooltipText"
    :aria-disabled="isChatDisabled"
    data-testid="ai-new-toggle"
    @mouseout="$emit('hide-tooltips')"
    @click="$emit('new-chat')"
  />
</template>
