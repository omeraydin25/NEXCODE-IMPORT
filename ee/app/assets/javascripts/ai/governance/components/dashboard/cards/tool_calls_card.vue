<script>
import { uniqueId } from 'lodash-es';
import { GlBadge, GlIcon, GlLink, GlTableLite, GlTooltipDirective } from '@gitlab/ui';
import { visitUrl } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import { __, s__, n__, sprintf, formatNumber } from '~/locale';
import getAiGovernanceToolCallsQuery from 'ee/ai/governance/graphql/queries/get_ai_governance_tool_calls.query.graphql';
import {
  ACTION_TYPE_BADGE_VARIANTS,
  AGENT_CLASS_ALL,
  TIMEFRAME_LAST_SEVEN_DAYS,
  TOOL_RISK_LABELS,
} from 'ee/ai/governance/constants';
import { auditEventsFilters, auditEventsHref, timeframeLabel } from 'ee/ai/governance/utils';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { PANEL_VIEW_AUDIT_EVENTS } from '../../side_panel/constants';
import DashboardListCard from './dashboard_list_card.vue';

const ACTION_TYPE_SQUARES = {
  READ: { class: 'gl-bg-blue-500', label: TOOL_RISK_LABELS.READ },
  WRITE: { class: 'gl-bg-orange-500', label: TOOL_RISK_LABELS.WRITE },
  DESTROY: { class: 'gl-bg-red-500', label: TOOL_RISK_LABELS.DESTROY },
};
const UNCLASSIFIED_SQUARE = {
  class: 'gl-bg-neutral-400',
  label: TOOL_RISK_LABELS.UNCLASSIFIED,
};

export default {
  name: 'ToolCallsCard',
  components: {
    DashboardListCard,
    GlBadge,
    GlIcon,
    GlLink,
    GlTableLite,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagsMixin(), InternalEvents.mixin()],
  inject: {
    // Set by the dashboard when the GA layout is on, to show the GA card titles.
    aiGovernanceGaLayout: { default: false },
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
    timeframe: {
      type: String,
      required: false,
      default: TIMEFRAME_LAST_SEVEN_DAYS,
    },
  },
  apollo: {
    toolCalls: {
      query: getAiGovernanceToolCallsQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          timeframe: this.timeframe,
          agentClass: this.agentClass,
        };
      },
      update(data) {
        this.hasError = false;
        const namespace = this.isProjectMode ? data.project : data.group;
        return namespace?.aiGovernanceToolCalls || { nodes: [], approximate: false };
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      rowHintId: uniqueId('tool-calls-row-hint-'),
      toolCalls: { nodes: [], approximate: false },
      hasError: false,
    };
  },
  computed: {
    timeframeSubtitle() {
      return timeframeLabel(this.timeframe);
    },
    cardTitle() {
      return this.aiGovernanceGaLayout
        ? s__('AiGovernance|Most called tools')
        : s__('AiGovernance|Top tools by calls');
    },
    isProjectMode() {
      return Boolean(this.projectId);
    },
    loading() {
      return this.$apollo.queries.toolCalls.loading;
    },
    tools() {
      return (this.toolCalls?.nodes || []).map((tool) => {
        const filters = {
          ...(this.toolFilterEnabled && { toolName: tool.toolName }),
          agentClass: this.agentClass,
        };

        return {
          key: tool.toolName,
          name: tool.title || tool.toolName,
          actionType: tool.actionType,
          badgeVariant: ACTION_TYPE_BADGE_VARIANTS[tool.actionType],
          square: ACTION_TYPE_SQUARES[tool.actionType] ?? UNCLASSIFIED_SQUARE,
          callsLabel: sprintf(
            n__('AiGovernance|%{count} call', 'AiGovernance|%{count} calls', tool.count),
            { count: formatNumber(tool.count) },
          ),
          callCount: formatNumber(tool.count),
          filters: auditEventsFilters(this.timeframe, filters),
          href: auditEventsHref(this.timeframe, filters),
        };
      });
    },
    // Audit events only filters by tool on the sessions API and behind its flag, so without
    // them the row opens the report for the card's window and agent class.
    toolFilterEnabled() {
      return Boolean(
        this.glFeatures.aiGovernanceSessionsApi && this.glFeatures.aiGovernanceAuditEventsFilters,
      );
    },
    isApproximate() {
      return Boolean(this.toolCalls?.approximate);
    },
    isEmpty() {
      return !this.loading && !this.hasError && this.tools.length === 0;
    },
    errorText() {
      return this.hasError ? s__('AiGovernance|Failed to load tool calls.') : '';
    },
  },
  methods: {
    // The panel lists the sessions that called the tool. Without the tool filter it would
    // list every session, so the row keeps its link then.
    openTool(event, tool) {
      if (
        !this.openGovernancePanel ||
        !this.toolFilterEnabled ||
        event.metaKey ||
        event.ctrlKey ||
        event.shiftKey
      ) {
        return false;
      }

      event.preventDefault();
      this.openGovernancePanel(PANEL_VIEW_AUDIT_EVENTS, {
        filters: tool.filters,
        title: tool.name,
      });
      return true;
    },
    onRowClicked(item, _index, event) {
      this.trackEvent('click_card_link_on_ai_governance_dashboard', {
        label: 'top_tools',
        property: 'row',
      });

      if (!this.openTool(event, item)) {
        visitUrl(item.href, event.metaKey || event.ctrlKey || event.shiftKey);
      }
    },
  },
  viewAllHref: '?tab=tool-management',
  tableFields: [
    { key: 'name', label: __('Tool'), isRowHeader: true },
    {
      key: 'callCount',
      label: s__('AiGovernance|Calls'),
      // GlTableLite ignores thAlignRight, so the header alignment is set directly.
      thClass: 'gl-text-right',
      tdClass: 'gl-text-right gl-whitespace-nowrap',
    },
  ],
};
</script>

<template>
  <dashboard-list-card
    :title="cardTitle"
    :subtitle="timeframeSubtitle"
    :view-all-text="s__('AiGovernance|View all tools in tool management')"
    :view-all-href="$options.viewAllHref"
    :loading="loading"
    :error-text="errorText"
    :is-empty="isEmpty"
    :empty-text="s__('AiGovernance|No tool calls in this period.')"
    tracking-label="top_tools"
  >
    <template v-if="aiGovernanceGaLayout" #table>
      <gl-table-lite
        :items="tools"
        :fields="$options.tableFields"
        primary-key="key"
        class="gl-mb-0"
        hover
        tbody-tr-class="gl-cursor-pointer"
        :tbody-tr-attr="{ 'aria-describedby': rowHintId }"
        data-testid="tool-calls-table"
        @row-clicked="onRowClicked"
      >
        <template #cell(name)="{ item }">
          <span class="gl-flex gl-items-center gl-gap-3">
            <span
              v-gl-tooltip
              :title="item.square.label"
              :class="item.square.class"
              class="gl-h-3 gl-w-3 gl-shrink-0 gl-rounded-sm"
              data-testid="tool-action-square"
            ></span>
            <span class="gl-sr-only" data-testid="tool-action-label">{{ item.square.label }}</span>
            <gl-link
              :href="item.href"
              class="gl-font-bold gl-text-default gl-break-anywhere"
              tabindex="-1"
              data-testid="tool-link"
              data-event-tracking="click_card_link_on_ai_governance_dashboard"
              data-event-label="top_tools"
              data-event-property="row"
              @click="openTool($event, item)"
              >{{ item.name }}</gl-link
            >
          </span>
        </template>
      </gl-table-lite>
      <span :id="rowHintId" hidden>{{ s__('AiGovernance|Opens the details') }}</span>
      <p
        v-if="isApproximate"
        class="gl-mb-0 gl-mt-3 gl-text-sm gl-text-subtle"
        data-testid="approximate-note"
      >
        {{ s__('AiGovernance|Counts are approximate on this instance.') }}
      </p>
    </template>

    <li
      v-for="tool in tools"
      :key="tool.key"
      class="gl-border-b gl-border-section last:gl-border-b-0"
    >
      <gl-link
        :href="tool.href"
        class="gl-flex gl-items-center gl-justify-between gl-gap-3 gl-p-4 gl-text-default hover:gl-bg-strong hover:gl-no-underline"
        data-testid="tool-call-row"
        data-event-tracking="click_card_link_on_ai_governance_dashboard"
        data-event-label="top_tools"
        data-event-property="row"
        @click="openTool($event, tool)"
      >
        <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-2">
          <span class="gl-truncate gl-font-bold" data-testid="tool-name">{{ tool.name }}</span>
          <gl-badge
            v-if="tool.badgeVariant"
            :variant="tool.badgeVariant"
            class="gl-shrink-0"
            data-testid="tool-action-type"
          >
            {{ tool.actionType }}
          </gl-badge>
        </span>
        <span
          class="gl-flex gl-shrink-0 gl-items-center gl-gap-2 gl-text-sm gl-text-subtle"
          data-testid="tool-count"
        >
          {{ tool.callsLabel }}
          <gl-icon name="chevron-right" />
        </span>
      </gl-link>
    </li>
    <li
      v-if="isApproximate"
      class="gl-p-4 gl-text-sm gl-text-subtle"
      data-testid="approximate-note"
    >
      {{ s__('AiGovernance|Counts are approximate on this instance.') }}
    </li>
  </dashboard-list-card>
</template>
