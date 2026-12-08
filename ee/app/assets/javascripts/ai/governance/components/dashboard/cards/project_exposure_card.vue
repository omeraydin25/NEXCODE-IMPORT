<script>
import { uniqueId } from 'lodash-es';
import { GlIcon, GlLink, GlTableLite } from '@gitlab/ui';
import { visitUrl } from '~/lib/utils/url_utility';
import { InternalEvents } from '~/tracking';
import { __, s__, n__, formatNumber } from '~/locale';
import ProjectAvatar from '~/vue_shared/components/project_avatar.vue';
import getProjectExposureQuery from 'ee/ai/governance/graphql/queries/get_project_exposure.query.graphql';
import { AGENT_CLASS_ALL, TIMEFRAME_LAST_SEVEN_DAYS } from 'ee/ai/governance/constants';
import { auditEventsFilters, auditEventsHref, timeframeLabel } from 'ee/ai/governance/utils';
import { PANEL_VIEW_AUDIT_EVENTS } from '../../side_panel/constants';
import DashboardListCard from './dashboard_list_card.vue';

const LIMIT = 5;

export default {
  name: 'ProjectExposureCard',
  components: {
    DashboardListCard,
    GlIcon,
    GlLink,
    GlTableLite,
    ProjectAvatar,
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
    topProjects: {
      query: getProjectExposureQuery,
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
        return (data.project ?? data.group)?.aiGovernanceMetrics?.topProjects || [];
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      rowHintId: uniqueId('project-exposure-row-hint-'),
      topProjects: [],
      hasError: false,
    };
  },
  computed: {
    timeframeSubtitle() {
      return timeframeLabel(this.timeframe);
    },
    cardTitle() {
      return this.aiGovernanceGaLayout
        ? s__('AiGovernance|Most active projects')
        : s__('AiGovernance|Top projects by agent sessions');
    },
    isProjectMode() {
      return Boolean(this.projectFullPath);
    },
    loading() {
      return this.$apollo.queries.topProjects.loading;
    },
    projects() {
      // AiGovernanceProjectActivity.project is nullable (user can't read the
      // project), so skip entries we can't resolve rather than throwing.
      return (this.topProjects || [])
        .filter((node) => node.project)
        .map((node) => {
          const filters = { projectPath: node.project.fullPath, agentClass: this.agentClass };

          return {
            id: node.project.id,
            name: node.project.name,
            sessions: n__('AiGovernance|%d session', 'AiGovernance|%d sessions', node.sessionCount),
            sessionCount: formatNumber(node.sessionCount),
            // The "Project" filter with the card's date window and agent class, for
            // the side panel, or as a deep link to the Audit events tab (the
            // filtered search seeds itself from these params).
            filters: auditEventsFilters(this.timeframe, filters),
            href: auditEventsHref(this.timeframe, filters),
          };
        });
    },
    isEmpty() {
      return !this.loading && !this.hasError && this.projects.length === 0;
    },
    errorText() {
      return this.hasError ? s__('AiGovernance|Failed to load project exposure.') : '';
    },
  },
  methods: {
    // A modified click keeps the link, so the Audit events tab can still open in a new tab.
    openProject(event, project) {
      if (!this.openGovernancePanel || event.metaKey || event.ctrlKey || event.shiftKey) {
        return false;
      }

      event.preventDefault();
      this.openGovernancePanel(PANEL_VIEW_AUDIT_EVENTS, {
        filters: project.filters,
        title: project.name,
      });
      return true;
    },
    onRowClicked(item, _index, event) {
      this.trackEvent('click_card_link_on_ai_governance_dashboard', {
        label: 'project_exposure',
        property: 'row',
      });

      if (!this.openProject(event, item)) {
        visitUrl(item.href, event.metaKey || event.ctrlKey || event.shiftKey);
      }
    },
  },
  viewAllHref: '?tab=agent-artifacts',
  tableFields: [
    { key: 'project', label: __('Project'), isRowHeader: true },
    {
      key: 'sessionCount',
      label: s__('AiGovernance|Sessions'),
      // GlTableLite ignores thAlignRight, so the header alignment is set directly.
      thClass: 'gl-text-right',
      tdClass: 'gl-text-right',
    },
  ],
};
</script>

<template>
  <dashboard-list-card
    :title="cardTitle"
    :subtitle="timeframeSubtitle"
    :view-all-text="s__('AiGovernance|View all projects')"
    :view-all-href="$options.viewAllHref"
    :loading="loading"
    :error-text="errorText"
    :is-empty="isEmpty"
    :empty-text="s__('AiGovernance|No recent project exposure.')"
    tracking-label="project_exposure"
  >
    <template v-if="aiGovernanceGaLayout" #table>
      <gl-table-lite
        :items="projects"
        :fields="$options.tableFields"
        primary-key="id"
        class="gl-mb-0"
        hover
        tbody-tr-class="gl-cursor-pointer"
        :tbody-tr-attr="{ 'aria-describedby': rowHintId }"
        data-testid="project-exposure-table"
        @row-clicked="onRowClicked"
      >
        <template #cell(project)="{ item }">
          <span class="gl-flex gl-items-center gl-gap-2">
            <project-avatar :project-id="item.id" :project-name="item.name" :size="16" :alt="''" />
            <gl-link
              :href="item.href"
              class="gl-font-bold gl-text-default"
              tabindex="-1"
              data-testid="project-exposure-link"
              data-event-tracking="click_card_link_on_ai_governance_dashboard"
              data-event-label="project_exposure"
              data-event-property="row"
              @click="openProject($event, item)"
              >{{ item.name }}</gl-link
            >
          </span>
        </template>
      </gl-table-lite>
      <span :id="rowHintId" hidden>{{ s__('AiGovernance|Opens the details') }}</span>
    </template>

    <li
      v-for="project in projects"
      :key="project.id"
      class="gl-border-b gl-border-section last:gl-border-b-0"
    >
      <gl-link
        :href="project.href"
        class="gl-flex gl-items-center gl-justify-between gl-gap-3 gl-p-4 gl-text-default hover:gl-bg-strong hover:gl-no-underline"
        data-testid="project-exposure-row"
        data-event-tracking="click_card_link_on_ai_governance_dashboard"
        data-event-label="project_exposure"
        data-event-property="row"
        @click="openProject($event, project)"
      >
        <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
          <gl-icon name="project" class="gl-shrink-0 gl-text-subtle" />
          <span class="gl-truncate gl-font-bold">{{ project.name }}</span>
        </span>
        <span class="gl-flex gl-shrink-0 gl-items-center gl-gap-2 gl-text-sm gl-text-subtle">
          {{ project.sessions }}
          <gl-icon name="chevron-right" />
        </span>
      </gl-link>
    </li>
  </dashboard-list-card>
</template>
