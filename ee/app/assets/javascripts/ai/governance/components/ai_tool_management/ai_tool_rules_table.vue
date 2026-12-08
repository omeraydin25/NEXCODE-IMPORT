<script>
import {
  GlAlert,
  GlBadge,
  GlIcon,
  GlKeysetPagination,
  GlLoadingIcon,
  GlTable,
  GlTruncate,
  GlTooltipDirective,
} from '@gitlab/ui';
import GITLAB_LOGO_SVG_URL from '@gitlab/svgs/dist/illustrations/gitlab_logo.svg?url';
import { __, s__ } from '~/locale';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { ACTION_TYPE_BADGE_VARIANTS } from '../../constants';
import getAiToolRulesQuery from '../../graphql/queries/get_ai_tool_rules.query.graphql';
import AiToolRuleAccessControl from './ai_tool_rule_access_control.vue';
import AiToolRulesFilteredSearch from './ai_tool_rules_filtered_search.vue';

const DEFAULT_PAGE_SIZE = 20;

const READ_BYPASS_WARNING = s__(
  'AiGovernance|This tool can access any GitLab read endpoint. Changes to other read tools may not take effect if this tool remains on Allow.',
);
const COMMAND_BYPASS_WARNING = s__(
  'AiGovernance|This tool can invoke shell commands including git, curl, and file operations. It may bypass restrictions set on other tools.',
);

// Maps a tool id to an inline warning shown under its name in the tool list. These
// warnings surface known bypass paths so admins do not get a false sense of security
// when restricting more specific tools while leaving these on Allow. See #599795.
const TOOL_BYPASS_WARNINGS = {
  gitlab_api_get: READ_BYPASS_WARNING,
  gitlab_graphql: READ_BYPASS_WARNING,
  run_command: COMMAND_BYPASS_WARNING,
};

// Sources without a logo fall back to a neutral icon and their raw value.
const TOOL_SOURCES = {
  GITLAB: { name: __('GitLab'), logo: GITLAB_LOGO_SVG_URL },
  MCP: { name: s__('AiGovernance|MCP'), logo: null },
};

export default {
  name: 'AiToolRulesTable',
  components: {
    GlAlert,
    GlBadge,
    GlIcon,
    GlKeysetPagination,
    GlLoadingIcon,
    GlTable,
    GlTruncate,
    AiToolRuleAccessControl,
    AiToolRulesFilteredSearch,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin()],
  inject: {
    groupFullPath: {},
    projectFullPath: { default: '' },
    aiToolRulesEditable: { default: true },
  },
  apollo: {
    aiToolRules: {
      query: getAiToolRulesQuery,
      variables() {
        return {
          ...this.queryVariables,
          projectPath: this.projectFullPath || null,
        };
      },
      update(data) {
        return data.aiToolRules;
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
    floorRules: {
      query: getAiToolRulesQuery,
      // Read uncached: floor and effective rules both normalize to AiToolRule:<toolName>,
      // so caching both would collide in Apollo's store and clobber each other. The effective
      // query stays cached so writeFragment after a mutation keeps working.
      fetchPolicy: 'no-cache',
      skip() {
        return !this.projectFullPath;
      },
      variables() {
        return this.queryVariables;
      },
      update(data) {
        return data.aiToolRules.nodes;
      },
      result({ data }) {
        if (data) {
          this.floorError = false;
        }
      },
      error() {
        this.floorError = true;
      },
    },
  },
  data() {
    return {
      aiToolRules: null,
      floorRules: [],
      after: null,
      before: null,
      search: null,
      actionType: null,
      source: null,
      hasError: false,
      floorError: false,
    };
  },
  computed: {
    isProjectScoped() {
      return Boolean(this.projectFullPath);
    },
    queryVariables() {
      return {
        fullPath: this.groupFullPath,
        search: this.search || null,
        actionType: this.actionType || null,
        source: this.source || null,
        last: this.before ? DEFAULT_PAGE_SIZE : null,
        first: this.before ? null : DEFAULT_PAGE_SIZE,
        after: this.after,
        before: this.before,
      };
    },
    isLoading() {
      const floorLoading = this.isProjectScoped && this.$apollo.queries.floorRules.loading;
      return this.$apollo.queries.aiToolRules.loading || floorLoading;
    },
    items() {
      return this.aiToolRules?.nodes || [];
    },
    floorMap() {
      return this.floorRules.reduce((acc, rule) => {
        acc[rule.id] = {
          webAccess: rule.webAccess,
          localAccess: rule.localAccess,
          backgroundAccess: rule.backgroundAccess,
          externalSurfaceAccess: rule.externalSurfaceAccess,
        };
        return acc;
      }, {});
    },
    pageInfo() {
      return this.aiToolRules?.pageInfo || {};
    },
    showMessagingAccess() {
      return Boolean(this.glFeatures.duoToolGovernanceMessagingSurface);
    },
    fields() {
      if (this.showMessagingAccess) {
        // Four access columns at 1/8 each keep the total width at 12/12.
        return this.$options.fields.map((field) =>
          field.description ? { ...field, thClass: 'gl-w-1/8' } : field,
        );
      }

      return this.$options.fields.filter(({ key }) => key !== 'externalSurfaceAccess');
    },
    accessHeadSlots() {
      return this.fields.filter(({ description }) => description).map(({ key }) => `head(${key})`);
    },
  },
  fields: [
    {
      key: 'name',
      label: s__('AiGovernance|Tool name'),
      // Pinned so each row stays identifiable while the access columns scroll.
      thClass: 'gl-w-3/12 gl-sticky gl-left-0 gl-z-1 !gl-bg-default',
      tdClass: 'gl-sticky gl-left-0 gl-z-1 !gl-bg-default',
    },
    {
      key: 'source',
      label: s__('AiGovernance|Source'),
      thClass: 'gl-w-1/12 gl-hidden @lg/panel:!gl-table-cell',
      tdClass: 'gl-whitespace-nowrap gl-hidden @lg/panel:!gl-table-cell',
    },
    {
      key: 'actionType',
      label: s__('AiGovernance|Action'),
      thClass: 'gl-w-1/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'category',
      label: s__('AiGovernance|Category'),
      thClass: 'gl-w-1/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'webAccess',
      label: s__('AiGovernance|Cloud access'),
      description: s__('AiGovernance|Runs on GitLab as the user.'),
      thClass: 'gl-w-2/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'localAccess',
      label: s__('AiGovernance|Local access'),
      description: s__(
        "AiGovernance|Runs on the user's machine as the user. Local access is not currently enforced.",
      ),
      thClass: 'gl-w-2/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'backgroundAccess',
      label: s__('AiGovernance|Background access'),
      description: s__(
        'AiGovernance|Runs on GitLab as a service account, without waiting for anyone.',
      ),
      thClass: 'gl-w-2/12',
      tdClass: 'gl-whitespace-nowrap',
    },
    {
      key: 'externalSurfaceAccess',
      label: s__('AiGovernance|External surfaces for GitLab Duo'),
      description: s__(
        'AiGovernance|GitLab Duo conversations in the GitLab for Slack app. Uses Cloud access until set.',
      ),
      thClass: 'gl-w-2/12',
      tdClass: 'gl-whitespace-nowrap',
    },
  ],
  i18n: {
    inheritedFromGroup: s__('AiGovernance|Inherited from group'),
    overridesGroup: s__('AiGovernance|Overrides group'),
  },
  methods: {
    actionTypeBadgeVariant(actionType) {
      return ACTION_TYPE_BADGE_VARIANTS[actionType] ?? 'neutral';
    },
    floorValueFor(item, accessType) {
      return this.floorMap[item.id]?.[accessType] ?? null;
    },
    isOverridden(item, accessType) {
      const floorValue = this.floorValueFor(item, accessType);
      return floorValue !== null && item[accessType] !== floorValue;
    },
    // An unset External surfaces for GitLab Duo cell differs from the group only through the project's Cloud access rule.
    messagingInheritanceLabel(item) {
      if (!this.isOverridden(item, 'externalSurfaceAccess')) {
        return this.$options.i18n.inheritedFromGroup;
      }
      if (item.configuredAccess && !item.configuredAccess.externalSurfaceAccess) {
        return s__('AiGovernance|Follows project Cloud access');
      }

      return this.$options.i18n.overridesGroup;
    },
    sourceFor(source) {
      return TOOL_SOURCES[source] ?? { name: source, logo: null };
    },
    bypassWarningFor(toolId) {
      return TOOL_BYPASS_WARNINGS[toolId] ?? null;
    },
    handleNext(endCursor) {
      this.after = endCursor;
      this.before = null;
    },
    handlePrev(startCursor) {
      this.before = startCursor;
      this.after = null;
    },
    handleFilter({ search, actionType, source }) {
      // Filters apply across the full result set, so restart keyset pagination.
      this.after = null;
      this.before = null;
      this.search = search || null;
      this.actionType = actionType || null;
      this.source = source || null;
    },
  },
};
</script>

<template>
  <div>
    <gl-alert v-if="hasError" variant="danger" :dismissible="false" class="gl-mb-5">
      {{ s__('AiGovernance|Failed to load tool rules.') }}
    </gl-alert>

    <gl-alert
      v-if="floorError"
      variant="warning"
      :dismissible="false"
      class="gl-mb-5"
      data-testid="floor-load-error"
    >
      {{
        s__(
          'AiGovernance|Could not load group-level rules. Restriction enforcement may be incomplete.',
        )
      }}
    </gl-alert>

    <ai-tool-rules-filtered-search class="gl-mb-5" @filter="handleFilter" />

    <gl-table
      :fields="fields"
      :items="items"
      :busy="isLoading"
      show-empty
      responsive
      stacked="md"
      :tbody-tr-attr="{ 'data-testid': 'ai-tool-rule-row' }"
    >
      <template #table-busy>
        <gl-loading-icon size="lg" class="gl-my-5" />
      </template>

      <template #empty>
        <div class="gl-py-5 gl-text-center" data-testid="ai-tool-rules-empty">
          {{ s__('AiGovernance|No tool rules found.') }}
        </div>
      </template>

      <template #cell(name)="{ item }">
        <gl-truncate
          :text="item.name"
          class="gl-min-w-0 gl-max-w-full gl-font-monospace"
          with-tooltip
          data-testid="tool-name"
        />
        <div
          v-if="bypassWarningFor(item.id)"
          class="gl-mt-2 gl-text-sm gl-text-subtle"
          data-testid="tool-bypass-warning"
        >
          {{ bypassWarningFor(item.id) }}
        </div>
      </template>

      <template #cell(source)="{ item }">
        <div class="gl-flex gl-items-center gl-gap-2">
          <!-- eslint-disable @gitlab/vue-require-i18n-attribute-strings -->
          <img
            v-if="sourceFor(item.source).logo"
            :src="sourceFor(item.source).logo"
            alt=""
            class="gl-h-4 gl-w-4 gl-shrink-0"
            data-testid="tool-source-logo"
          />
          <!-- eslint-enable @gitlab/vue-require-i18n-attribute-strings -->
          <gl-icon
            v-else
            name="api"
            variant="subtle"
            class="gl-shrink-0"
            data-testid="tool-source-fallback-icon"
          />
          <gl-truncate
            :text="sourceFor(item.source).name"
            class="gl-min-w-0 gl-max-w-full gl-text-subtle"
            with-tooltip
            data-testid="tool-source"
          />
        </div>
      </template>

      <template #cell(actionType)="{ item }">
        <gl-badge :variant="actionTypeBadgeVariant(item.actionType)" data-testid="tool-action-type">
          {{ item.actionType }}
        </gl-badge>
      </template>

      <template #cell(category)="{ item }">
        <gl-truncate
          :text="item.category"
          class="gl-min-w-0 gl-max-w-full"
          with-tooltip
          data-testid="tool-category"
        />
      </template>

      <template #cell(webAccess)="{ item, field }">
        <ai-tool-rule-access-control
          :tool-rule="item"
          access-type="webAccess"
          :column-label="field.label"
          :group-full-path="groupFullPath"
          :project-full-path="projectFullPath"
          :floor-value="floorValueFor(item, 'webAccess')"
          :disabled="!aiToolRulesEditable"
          data-testid="tool-web-access-control"
        />
        <gl-badge
          v-if="isProjectScoped"
          variant="neutral"
          class="gl-mt-2"
          data-testid="tool-web-access-inheritance"
        >
          {{
            isOverridden(item, 'webAccess')
              ? $options.i18n.overridesGroup
              : $options.i18n.inheritedFromGroup
          }}
        </gl-badge>
      </template>

      <template #cell(localAccess)="{ item, field }">
        <ai-tool-rule-access-control
          :tool-rule="item"
          access-type="localAccess"
          :column-label="field.label"
          :group-full-path="groupFullPath"
          :project-full-path="projectFullPath"
          :floor-value="floorValueFor(item, 'localAccess')"
          :disabled="!aiToolRulesEditable"
          data-testid="tool-local-access-control"
        />
        <gl-badge
          v-if="isProjectScoped"
          variant="neutral"
          class="gl-mt-2"
          data-testid="tool-local-access-inheritance"
        >
          {{
            isOverridden(item, 'localAccess')
              ? $options.i18n.overridesGroup
              : $options.i18n.inheritedFromGroup
          }}
        </gl-badge>
      </template>

      <template #cell(backgroundAccess)="{ item, field }">
        <ai-tool-rule-access-control
          :tool-rule="item"
          access-type="backgroundAccess"
          :column-label="field.label"
          :group-full-path="groupFullPath"
          :project-full-path="projectFullPath"
          :floor-value="floorValueFor(item, 'backgroundAccess')"
          :disabled="!aiToolRulesEditable"
          data-testid="tool-background-access-control"
        />
        <gl-badge
          v-if="isProjectScoped"
          variant="neutral"
          class="gl-mt-2"
          data-testid="tool-background-access-inheritance"
        >
          {{
            isOverridden(item, 'backgroundAccess')
              ? $options.i18n.overridesGroup
              : $options.i18n.inheritedFromGroup
          }}
        </gl-badge>
      </template>

      <template #cell(externalSurfaceAccess)="{ item, field }">
        <ai-tool-rule-access-control
          :tool-rule="item"
          access-type="externalSurfaceAccess"
          :column-label="field.label"
          fallback-access-type="webAccess"
          :group-full-path="groupFullPath"
          :project-full-path="projectFullPath"
          :floor-value="floorValueFor(item, 'externalSurfaceAccess')"
          :disabled="!aiToolRulesEditable"
          data-testid="tool-messaging-access-control"
        />
        <gl-badge
          v-if="isProjectScoped"
          variant="neutral"
          class="gl-mt-2"
          data-testid="tool-messaging-access-inheritance"
        >
          {{ messagingInheritanceLabel(item) }}
        </gl-badge>
      </template>

      <template v-for="slotName in accessHeadSlots" #[slotName]="{ label, field }">
        <span :key="slotName" v-gl-tooltip="field.description" tabindex="0">{{ label }}</span>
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
