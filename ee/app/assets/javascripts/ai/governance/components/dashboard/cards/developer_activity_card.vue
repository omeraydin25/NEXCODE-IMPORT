<script>
import { uniqueId } from 'lodash-es';
import { GlAvatar, GlIcon, GlLink, GlTableLite } from '@gitlab/ui';
import { visitUrl } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import { __, s__, n__, formatNumber } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import getDeveloperActivityQuery from 'ee/ai/governance/graphql/queries/get_developer_activity.query.graphql';
import { AGENT_CLASS_ALL, TIMEFRAME_LAST_SEVEN_DAYS } from 'ee/ai/governance/constants';
import { auditEventsFilters, auditEventsHref, timeframeLabel } from 'ee/ai/governance/utils';
import { PANEL_VIEW_AUDIT_EVENTS } from '../../side_panel/constants';
import DashboardListCard from './dashboard_list_card.vue';

const LIMIT = 5;

export default {
  name: 'DeveloperActivityCard',
  components: {
    DashboardListCard,
    GlAvatar,
    GlIcon,
    GlLink,
    GlTableLite,
  },
  mixins: [InternalEvents.mixin()],
  inject: {
    // Set by the dashboard when the GA layout is on, to show the GA card titles.
    aiGovernanceGaLayout: { default: false },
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
    topUsers: {
      query: getDeveloperActivityQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          limit: LIMIT,
          agentClass: this.agentClass,
          timeframe: this.timeframe,
        };
      },
      update(data) {
        return (data.project ?? data.group)?.aiGovernanceMetrics?.topUsers || [];
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      rowHintId: uniqueId('developer-activity-row-hint-'),
      topUsers: [],
      hasError: false,
    };
  },
  computed: {
    timeframeSubtitle() {
      return timeframeLabel(this.timeframe);
    },
    cardTitle() {
      return this.aiGovernanceGaLayout
        ? s__('AiGovernance|Most active users')
        : s__('AiGovernance|Most active developers using agents');
    },
    isProjectMode() {
      return Boolean(this.projectFullPath);
    },
    loading() {
      return this.$apollo.queries.topUsers.loading;
    },
    users() {
      // AiGovernanceUserActivity.user is nullable (deleted/inaccessible user),
      // so skip entries we can't resolve rather than throwing on node.user.
      return (this.topUsers || [])
        .filter((node) => node.user)
        .map((node) => {
          const filters = { triggeredByUserId: node.user.id, agentClass: this.agentClass };

          return {
            id: node.user.id,
            entityId: getIdFromGraphQLId(node.user.id),
            name: node.user.name,
            avatarUrl: node.user.avatarUrl,
            sessions: n__('AiGovernance|%d session', 'AiGovernance|%d sessions', node.sessionCount),
            sessionCount: formatNumber(node.sessionCount),
            // The "Triggered by" filter with the card's date window and agent class, for
            // the side panel, or as a deep link to the Audit events tab (the
            // filtered search seeds itself from these params).
            filters: auditEventsFilters(this.timeframe, filters),
            href: auditEventsHref(this.timeframe, filters),
          };
        });
    },
    isEmpty() {
      return !this.loading && !this.hasError && this.users.length === 0;
    },
    errorText() {
      return this.hasError ? s__('AiGovernance|Failed to load developer activity.') : '';
    },
  },
  methods: {
    // A modified click keeps the link, so the Audit events tab can still open in a new tab.
    openDeveloper(event, user) {
      if (!this.openGovernancePanel || event.metaKey || event.ctrlKey || event.shiftKey) {
        return false;
      }

      event.preventDefault();
      this.openGovernancePanel(PANEL_VIEW_AUDIT_EVENTS, {
        filters: user.filters,
        title: user.name,
      });
      return true;
    },
    onRowClicked(item, _index, event) {
      this.trackEvent('click_card_link_on_ai_governance_dashboard', {
        label: 'developer_activity',
        property: 'row',
      });

      if (!this.openDeveloper(event, item)) {
        visitUrl(item.href, event.metaKey || event.ctrlKey || event.shiftKey);
      }
    },
  },
  viewAllHref: '?tab=agent-artifacts',
  tableFields: [
    { key: 'user', label: __('User'), isRowHeader: true, tdClass: '!gl-align-middle' },
    {
      key: 'sessionCount',
      label: s__('AiGovernance|Sessions'),
      // GlTableLite ignores thAlignRight, so the header alignment is set directly.
      thClass: 'gl-text-right',
      tdClass: 'gl-text-right !gl-align-middle',
    },
  ],
};
</script>

<template>
  <dashboard-list-card
    :title="cardTitle"
    :subtitle="timeframeSubtitle"
    :view-all-text="s__('AiGovernance|View all users')"
    :view-all-href="$options.viewAllHref"
    :loading="loading"
    :error-text="errorText"
    :is-empty="isEmpty"
    :empty-text="s__('AiGovernance|No recent developer activity.')"
    tracking-label="developer_activity"
  >
    <template v-if="aiGovernanceGaLayout" #table>
      <gl-table-lite
        :items="users"
        :fields="$options.tableFields"
        primary-key="id"
        class="gl-mb-0"
        hover
        tbody-tr-class="gl-cursor-pointer"
        :tbody-tr-attr="{ 'aria-describedby': rowHintId }"
        data-testid="developer-activity-table"
        @row-clicked="onRowClicked"
      >
        <template #cell(user)="{ item }">
          <span class="gl-flex gl-items-center gl-gap-3">
            <gl-avatar
              :src="item.avatarUrl"
              :entity-id="item.entityId"
              :entity-name="item.name"
              :size="24"
              :alt="''"
            />
            <gl-link
              :href="item.href"
              class="gl-font-bold gl-text-default"
              tabindex="-1"
              data-testid="developer-activity-link"
              data-event-tracking="click_card_link_on_ai_governance_dashboard"
              data-event-label="developer_activity"
              data-event-property="row"
              @click="openDeveloper($event, item)"
              >{{ item.name }}</gl-link
            >
          </span>
        </template>
      </gl-table-lite>
      <span :id="rowHintId" hidden>{{ s__('AiGovernance|Opens the details') }}</span>
    </template>

    <li
      v-for="user in users"
      :key="user.id"
      class="gl-border-b gl-border-section last:gl-border-b-0"
    >
      <gl-link
        :href="user.href"
        class="gl-flex gl-items-center gl-justify-between gl-gap-3 gl-p-4 gl-text-default hover:gl-bg-strong hover:gl-no-underline"
        data-testid="developer-activity-row"
        data-event-tracking="click_card_link_on_ai_governance_dashboard"
        data-event-label="developer_activity"
        data-event-property="row"
        @click="openDeveloper($event, user)"
      >
        <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
          <gl-avatar :entity-id="user.entityId" :entity-name="user.name" :size="24" />
          <span class="gl-truncate gl-font-bold">{{ user.name }}</span>
        </span>
        <span class="gl-flex gl-shrink-0 gl-items-center gl-gap-2 gl-text-sm gl-text-subtle">
          {{ user.sessions }}
          <gl-icon name="chevron-right" />
        </span>
      </gl-link>
    </li>
  </dashboard-list-card>
</template>
