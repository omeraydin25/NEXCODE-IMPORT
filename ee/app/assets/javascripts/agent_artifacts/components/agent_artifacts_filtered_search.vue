<script>
import { GlFilteredSearch, GlFilteredSearchToken } from '@gitlab/ui';
import {
  OPERATORS_IS,
  OPERATORS_IS_NOT,
} from '~/vue_shared/components/filtered_search_bar/constants';
import { queryToObject } from '~/lib/utils/url_utility';
import { convertToSnakeCase } from '~/lib/utils/text_utility';
import { s__ } from '~/locale';
import { InternalEvents } from '~/tracking';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  AGENT_CLASS_EXTERNAL,
  AGENT_CLASS_INTERNAL_DAP,
  CONNECTED_AGENT_TYPE_OPTIONS,
  TOOL_RISK_OPTIONS,
} from 'ee/ai/governance/constants';
import DateToken from '~/vue_shared/components/filtered_search_bar/tokens/date_token.vue';
import { STATUS_HAS_VIOLATION, STATUS_NO_VIOLATIONS } from '../constants';
import ProjectToken from './tokens/project_token.vue';
import TriggeredByToken from './tokens/triggered_by_token.vue';
import ToolNameToken from './tokens/tool_name_token.vue';

// Filter types that can be pre-set from the URL or `initialFilters`, deep-linked from the
// dashboard Developer activity (triggeredByUserId), Project exposure (projectPath),
// Top tools (toolName), Tool calls by action (toolRisk), Agents by provider (flowType) and
// Most used agents (agentType) cards, with the card's date window and agent class, and from a
// shared link to the sessions with a violation (violationStatus).
const URL_FILTER_TYPES = [
  'triggeredByUserId',
  'projectPath',
  'toolName',
  'toolRisk',
  'startTimeAfter',
  'agentClass',
  'flowType',
  'agentType',
  'violationStatus',
];

// Labels sent with the apply filter event; the per-filter metrics filter on
// them. Both spellings of the agent token count under `agent`. A token type
// that is not listed is tracked under its snake_case name.
const FILTER_TRACKING_LABELS = {
  startTimeAfter: 'created_after',
  startTimeBefore: 'created_before',
  projectPath: 'project',
  triggeredByUserId: 'triggered_by',
  flowType: 'flow_type',
  agentType: 'agent',
  agent: 'agent',
};

const VIOLATION_STATUSES = [STATUS_HAS_VIOLATION, STATUS_NO_VIOLATIONS];

// A Status value from a link or typed in that is not one of its options would filter by the opposite.
const isKnownValue = (type, data) =>
  type !== 'violationStatus' || VIOLATION_STATUSES.includes(data);

const filterTrackingLabel = (type) => FILTER_TRACKING_LABELS[type] || convertToSnakeCase(type);

const filterKey = ({ type, value }) => JSON.stringify([type, value.operator, value.data]);

export default {
  name: 'AgentArtifactsFilteredSearch',
  components: {
    GlFilteredSearch,
  },
  mixins: [glFeatureFlagsMixin(), InternalEvents.mixin()],
  inject: {
    groupId: { default: null },
    groupFullPath: { default: null },
    projectFullPath: { default: null },
    clickHouseEnabled: { default: false },
  },
  props: {
    // Filters to open with, keyed by token type, instead of the URL's. The dashboard
    // side panel passes them, since the page URL belongs to the dashboard.
    initialFilters: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['filter'],
  data() {
    return {
      filterValue: [],
    };
  },
  computed: {
    isProjectMode() {
      return Boolean(this.projectFullPath);
    },
    tokens() {
      return [
        {
          type: 'startTimeAfter',
          icon: 'calendar',
          title: s__('AgentArtifacts|Created after'),
          token: DateToken,
          unique: true,
          operators: OPERATORS_IS,
        },
        {
          type: 'startTimeBefore',
          icon: 'calendar',
          title: s__('AgentArtifacts|Created before'),
          token: DateToken,
          unique: true,
          operators: OPERATORS_IS,
        },
        !this.isProjectMode &&
          this.groupId && {
            type: 'projectPath',
            icon: 'project',
            title: s__('AgentArtifacts|Project'),
            token: ProjectToken,
            unique: true,
            operators: OPERATORS_IS_NOT,
          },
        {
          type: 'triggeredByUserId',
          icon: 'user',
          title: s__('AgentArtifacts|Triggered by'),
          token: TriggeredByToken,
          unique: true,
          operators: OPERATORS_IS_NOT,
          fullPath: this.projectFullPath || this.groupFullPath,
          isProject: this.isProjectMode,
          valueField: 'id',
          defaultUsers: [],
        },
        // Only the sessions API filters by tool, only on ClickHouse, and behind its flag until
        // the backend lands.
        this.glFeatures.aiGovernanceSessionsApi &&
          this.glFeatures.aiGovernanceAuditEventsFilters &&
          this.clickHouseEnabled && {
            type: 'toolName',
            icon: 'api',
            title: s__('AgentArtifacts|Tool'),
            token: ToolNameToken,
            unique: true,
            operators: OPERATORS_IS,
          },
        // Sessions with a call of that action type, from the same tool-call events.
        this.glFeatures.aiGovernanceSessionsApi &&
          this.glFeatures.aiGovernanceAuditEventsFilters &&
          this.glFeatures.aiGovernanceToolRiskFilter &&
          this.clickHouseEnabled && {
            type: 'toolRisk',
            icon: 'shield',
            title: s__('AgentArtifacts|Tool action'),
            token: GlFilteredSearchToken,
            unique: true,
            operators: OPERATORS_IS,
            options: TOOL_RISK_OPTIONS,
          },
        {
          type: 'agentClass',
          icon: 'tanuki-ai',
          title: s__('AgentArtifacts|Agent class'),
          token: GlFilteredSearchToken,
          unique: true,
          operators: OPERATORS_IS,
          options: [
            { value: AGENT_CLASS_INTERNAL_DAP, title: s__('AiGovernance|DAP') },
            { value: AGENT_CLASS_EXTERNAL, title: s__('AiGovernance|Connected') },
          ],
        },
        // Only the sessions API queries support filtering by flow type.
        this.glFeatures.aiGovernanceSessionsApi && {
          type: 'flowType',
          icon: 'flow-ai',
          title: s__('AgentArtifacts|Flow type'),
          token: GlFilteredSearchToken,
          unique: true,
          operators: OPERATORS_IS_NOT,
        },
        // Only the sessions API filters by agent, behind its own flag until the backend lands.
        this.glFeatures.aiGovernanceSessionsApi &&
          this.glFeatures.aiGovernanceAuditEventsFilters && {
            type: 'agentType',
            icon: 'connected',
            title: s__('AgentArtifacts|Agent'),
            token: GlFilteredSearchToken,
            unique: true,
            operators: OPERATORS_IS,
            options: CONNECTED_AGENT_TYPE_OPTIONS,
          },
        this.glFeatures.aiGovernanceSessionsApi &&
          this.glFeatures.aiGovernanceViolations &&
          this.clickHouseEnabled && {
            type: 'violationStatus',
            icon: 'warning',
            title: s__('AgentArtifacts|Status'),
            token: GlFilteredSearchToken,
            unique: true,
            operators: OPERATORS_IS,
            options: [
              { value: STATUS_HAS_VIOLATION, title: s__('AgentArtifacts|Has violation') },
              { value: STATUS_NO_VIOLATIONS, title: s__('AgentArtifacts|No violations') },
            ],
          },
      ].filter(Boolean);
    },
  },
  created() {
    // Seed the filter from initialFilters or the URL params, so links from the dashboard
    // cards open with the filter already applied. Only seed types that exist as a token
    // in the current mode (projectPath has no token in project mode), so we never
    // create an orphan filter chip.
    const params = this.initialFilters ?? queryToObject(window.location.search);
    const availableTypes = new Set(this.tokens.map((token) => token.type));
    const seeded = URL_FILTER_TYPES.filter(
      (type) => params[type] && availableTypes.has(type) && isKnownValue(type, params[type]),
    ).map((type) => ({
      type,
      value: { data: params[type], operator: '=' },
    }));

    // Filters already counted: a search tracks only the ones added or changed since the
    // last one, and filters from the URL never count because the user did not apply them.
    this.trackedFilterKeys = new Set(seeded.map(filterKey));

    if (!seeded.length) return;

    this.filterValue = seeded;
    // Emit after the initial render so the sibling table is mounted and applies
    // the filter; emitting during created() runs before the table can react, so
    // the results would not update. Not tracked: the user applied nothing.
    this.$nextTick(() => this.emitFilter());
  },
  methods: {
    handleSubmit() {
      // Blurring completes the active token; free-text tokens have no suggestion to
      // select, so Enter alone would leave them editable.
      this.$refs.filteredSearch.$el
        .querySelector('.gl-filtered-search-token-segment-input')
        ?.blur();

      const applied = this.appliedFilters();

      applied
        .filter((filter) => !this.trackedFilterKeys.has(filterKey(filter)))
        .forEach(({ type }) => {
          this.trackEvent('apply_filter_on_ai_audit_events_report', {
            label: filterTrackingLabel(type),
          });
        });
      this.trackedFilterKeys = new Set(applied.map(filterKey));

      this.emitFilter();
    },
    handleClear() {
      this.trackedFilterKeys = new Set();
      this.$emit('filter', {});
    },
    appliedFilters() {
      return this.filterValue.filter(
        ({ value }) => value?.data && (value.operator === '=' || value.operator === '!='),
      );
    },
    emitFilter() {
      const variables = {};
      const notFilters = {};

      this.appliedFilters().forEach(({ type, value: { data, operator } }) => {
        if (type === 'violationStatus') {
          if (isKnownValue(type, data)) variables.hasViolation = data === STATUS_HAS_VIOLATION;
        } else if (operator === '=') {
          variables[type] = data;
        } else {
          notFilters[type] = data;
        }
      });

      if (Object.keys(notFilters).length > 0) {
        variables.not = notFilters;
      }

      this.$emit('filter', variables);
    },
  },
};
</script>

<template>
  <gl-filtered-search
    ref="filteredSearch"
    v-model="filterValue"
    :placeholder="s__('AgentArtifacts|Filter sessions')"
    :available-tokens="tokens"
    terms-as-tokens
    @submit="handleSubmit"
    @clear="handleClear"
  />
</template>
