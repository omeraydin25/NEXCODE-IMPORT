<script>
import { GlBadge, GlButton, GlIcon, GlLink, GlTooltipDirective } from '@gitlab/ui';
import { s__, n__, sprintf, formatNumber } from '~/locale';
import { groupSecurityVulnerabilitiesPath } from 'ee/lib/utils/path_helpers/group';
import { projectSecurityVulnerabilityReportIndexPath } from 'ee/lib/utils/path_helpers/project';
import { SEVERITY_LEVELS } from 'ee/security_dashboard/constants';
import getSkillguardSummaryQuery from 'ee/ai/governance/graphql/queries/get_skillguard_summary.query.graphql';
import {
  SKILLGUARD_CARD_ROW_LIMIT,
  SKILLGUARD_SCANNER_ID,
  SKILLGUARD_IDENTIFIER_NAME,
  SKILLGUARD_SEVERITIES,
  SKILLGUARD_SEVERITY_VERDICTS,
  SKILLGUARD_SKILL_TOOLTIPS,
} from 'ee/ai/governance/constants';
import { parseSkillguardDetails } from 'ee/ai/governance/utils';
import { PANEL_VIEW_SKILL } from '../../side_panel/constants';
import DashboardListCard from './dashboard_list_card.vue';

export default {
  name: 'SkillguardCard',
  components: {
    DashboardListCard,
    GlBadge,
    GlButton,
    GlIcon,
    GlLink,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  inject: {
    // Set by the dashboard when the GA layout is on, to show the GA card titles.
    aiGovernanceGaLayout: { default: false },
    projectId: { default: null },
    groupFullPath: { default: null },
    projectFullPath: { default: null },
    openGovernancePanel: { default: null },
    skillguardStatus: { default: null },
  },
  apollo: {
    skillguard: {
      query: getSkillguardSummaryQuery,
      variables() {
        return {
          groupFullPath: this.groupFullPath || '',
          projectFullPath: this.projectFullPath || '',
          isProject: this.isProjectMode,
          scanner: [SKILLGUARD_SCANNER_ID],
          limit: SKILLGUARD_CARD_ROW_LIMIT,
        };
      },
      update(data) {
        const namespace = this.isProjectMode ? data.project : data.group;

        return {
          counts: namespace?.vulnerabilitySeveritiesCount || {},
          skills: namespace?.vulnerabilities?.nodes || [],
        };
      },
      error() {
        this.hasError = true;
      },
    },
  },
  data() {
    return {
      skillguard: { counts: {}, skills: [] },
      hasError: false,
    };
  },
  computed: {
    cardTitle() {
      return this.aiGovernanceGaLayout
        ? s__('AiGovernance|Most risky skills')
        : s__('AiGovernance|Most vulnerable skills');
    },
    // The GA panel title is an h3, so the empty-state title sits one level below it.
    emptyTitleTag() {
      return this.aiGovernanceGaLayout ? 'h4' : 'h3';
    },
    isProjectMode() {
      return Boolean(this.projectId);
    },
    loading() {
      return this.$apollo.queries.skillguard.loading;
    },
    // Present severities only, so the bar has no zero-width segment.
    presentSeverities() {
      return SKILLGUARD_SEVERITIES.map((key) => ({
        key,
        count: this.skillguard.counts?.[key] || 0,
      })).filter(({ count }) => count > 0);
    },
    totalFlagged() {
      return this.presentSeverities.reduce((sum, { count }) => sum + count, 0);
    },
    // Share of the flagged total, not of all skills scanned: safe skills are never
    // published as findings, so no scanned denominator exists.
    riskBarSegments() {
      return this.presentSeverities.map(({ key, count }) => ({
        key,
        label: this.severityCountLabel(key, count),
        style: { width: `${(count / this.totalFlagged) * 100}%` },
      }));
    },
    countsLabel() {
      return this.presentSeverities
        .map(({ key, count }) => this.severityCountLabel(key, count))
        .join(' · ');
    },
    totalLabel() {
      return sprintf(
        n__(
          'AiGovernance|%{count} flagged skill',
          'AiGovernance|%{count} flagged skills',
          this.totalFlagged,
        ),
        { count: formatNumber(this.totalFlagged) },
      );
    },
    skills() {
      return this.skillguard.skills.map((skill) => {
        // Nullable on VulnerabilityType; avoids a `severity-undefined` icon and class.
        const severity = skill.severity?.toLowerCase() || 'unknown';
        // The analyzer sets verdict and severity independently, so a High finding can be malicious.
        const { verdict: analyzerVerdict } = parseSkillguardDetails(skill.details);
        const verdict = Object.hasOwn(SKILLGUARD_SKILL_TOOLTIPS, analyzerVerdict)
          ? analyzerVerdict
          : SKILLGUARD_SEVERITY_VERDICTS[severity];
        const projectName = skill.project?.name || '';

        return {
          id: skill.id,
          name: skill.title,
          severity,
          severityLabel: SEVERITY_LEVELS[severity] || severity,
          projectName,
          tooltip: this.skillTooltip(verdict, projectName),
          href: skill.vulnerabilityPath,
        };
      });
    },
    // The filtered search seeds each token from a query param named after it. The
    // scopes differ in route and available token: group has no scanner token, so
    // `?scanner=` would be silently dropped there and it filters by identifier.
    viewAllHref() {
      const [path, query] = this.isProjectMode
        ? [
            projectSecurityVulnerabilityReportIndexPath(this.projectFullPath),
            { scanner: SKILLGUARD_SCANNER_ID },
          ]
        : [
            groupSecurityVulnerabilitiesPath(this.groupFullPath),
            { identifier: SKILLGUARD_IDENTIFIER_NAME },
          ];

      return `${path}?${new URLSearchParams(query).toString()}`;
    },
    isEmpty() {
      return !this.loading && !this.hasError && this.skills.length === 0;
    },
    // The view-all link waits for results, so it never opens an empty report.
    hasResults() {
      return !this.loading && !this.hasError && this.skills.length > 0;
    },
    // With no findings, say why: SkillGuard cannot run here, is off, has not scanned yet, its latest scan
    // failed, or it scanned and found nothing. Without the server status, keep the generic message.
    emptyState() {
      const { i18n } = this.$options;
      const status = this.skillguardStatus;

      if (!status) return { message: i18n.empty };

      if (status.licensed === false) return { icon: 'lock', message: i18n.unavailable };
      if (!status.available) {
        return {
          icon: 'information-o',
          title: i18n.limitedBeta,
          message: i18n.limitedBetaDescription,
        };
      }

      // A scan result wins over the flow selection: on a group dashboard a project can scan on its subgroup's
      // selection while the top-level group leaves SkillGuard out. The server drops results once flows are off.
      if (status.configured) {
        if (status.scanned) return { icon: 'check-circle', message: i18n.noFindings };
        // A failing scanner never reaches a first scan, so don't promise one.
        if (status.scanFailed) return { icon: 'warning', message: i18n.scanFailed };
      }

      if (!status.configured || !status.enabled) {
        const enablePath = this.enablePath(status);

        return enablePath
          ? { icon: 'shield', title: i18n.off, message: i18n.turnOn, enablePath }
          : { icon: 'shield', title: i18n.off, message: this.askMessage(status) };
      }

      return { icon: 'hourglass', title: i18n.waiting, message: i18n.waitingDescription };
    },
    errorText() {
      return this.hasError ? s__('AiGovernance|Failed to load SkillGuard results.') : '';
    },
  },
  methods: {
    // The switch that is still off, when this user can turn it on: the SkillGuard scan profile in Security
    // configuration, then the flow. A project that turns the flow off itself is fixed in its own settings.
    // A flow selection from a subgroup, or a toggle a group locked, is not the project's to fix.
    enablePath(status) {
      if (!status.configured) return status.canConfigure ? status.configurePath : null;

      if (status.disabledByProject) {
        return status.projectFixable && status.canEnableProject ? status.projectSettingsPath : null;
      }

      return status.canEnable ? status.settingsPath : null;
    },
    // Who can turn on the missing switch: a Maintainer attaches profiles and changes a project's own setting,
    // the group's GitLab Duo settings and a setting a group controls need a group Owner.
    askMessage(status) {
      const { i18n } = this.$options;

      if (!status.configured) return i18n.askMaintainer;
      if (status.disabledByProject && status.projectFixable) return i18n.askMaintainer;

      return i18n.askOwner;
    },
    // A modified click keeps the link, so the vulnerability can still open in a new tab.
    openSkill(event, skill) {
      if (!this.openGovernancePanel || event.metaKey || event.ctrlKey || event.shiftKey) return;

      event.preventDefault();
      this.openGovernancePanel(PANEL_VIEW_SKILL, {
        vulnerabilityId: skill.id,
        title: skill.name,
        href: skill.href,
      });
    },
    severityCountLabel(key, count) {
      return sprintf(s__('AiGovernance|%{count} %{severity}'), {
        count: formatNumber(count),
        severity: SEVERITY_LEVELS[key] || key,
      });
    },
    // Tooltips render as text, so the project name is not HTML-escaped here.
    // Findings without a verdict get no tooltip; their icon already names the severity.
    skillTooltip(verdict, projectName) {
      const tooltips = SKILLGUARD_SKILL_TOOLTIPS[verdict];
      if (!tooltips) return '';

      return projectName
        ? sprintf(tooltips.skillInProject, { project: projectName }, false)
        : tooltips.skill;
    },
  },
  i18n: {
    empty: s__('AiGovernance|No skills have been flagged by SkillGuard.'),
    unavailable: s__(
      'AiGovernance|SkillGuard needs GitLab Ultimate and the GitLab Duo Agent Platform.',
    ),
    limitedBeta: s__('AiGovernance|SkillGuard is in limited beta'),
    limitedBetaDescription: s__('AiGovernance|To join, contact your GitLab account team.'),
    off: s__('AiGovernance|SkillGuard is off'),
    turnOn: s__('AiGovernance|Turn it on to find risky skills your agents use.'),
    askMaintainer: s__('AiGovernance|Ask a Maintainer to turn it on.'),
    askOwner: s__('AiGovernance|Ask a group Owner to turn it on.'),
    configureNow: s__('AiGovernance|Configure now'),
    waiting: s__('AiGovernance|Waiting for the first scan'),
    waitingDescription: s__('AiGovernance|Results show after the next default-branch pipeline.'),
    scanFailed: s__(
      'AiGovernance|A SkillGuard scan failed. Check the SkillGuard job log for errors.',
    ),
    noFindings: s__('AiGovernance|No risky skills found.'),
  },
};
</script>

<template>
  <dashboard-list-card
    :title="cardTitle"
    :view-all-text="s__('AiGovernance|View all vulnerable skills')"
    :view-all-href="hasResults ? viewAllHref : null"
    :loading="loading"
    :error-text="errorText"
    :is-empty="isEmpty"
    tracking-label="skillguard"
  >
    <template #title-badge>
      <gl-badge>{{ s__('AiGovernance|SkillGuard') }}</gl-badge>
    </template>

    <template #empty>
      <div class="gl-flex gl-flex-col gl-items-center gl-gap-2">
        <gl-icon
          v-if="emptyState.icon"
          :name="emptyState.icon"
          :size="24"
          class="gl-mb-2"
          data-testid="skillguard-empty-icon"
        />
        <component
          :is="emptyTitleTag"
          v-if="emptyState.title"
          class="gl-m-0 gl-text-base gl-font-bold gl-text-default"
          data-testid="skillguard-empty-title"
        >
          {{ emptyState.title }}
        </component>
        <p class="gl-m-0" data-testid="skillguard-empty-message">{{ emptyState.message }}</p>
        <gl-button
          v-if="emptyState.enablePath"
          :href="emptyState.enablePath"
          variant="confirm"
          class="gl-mt-3"
          data-testid="skillguard-enable-button"
          data-event-tracking="click_card_link_on_ai_governance_dashboard"
          data-event-label="skillguard"
          data-event-property="enable"
        >
          {{ $options.i18n.configureNow }}
        </gl-button>
      </div>
    </template>

    <li class="gl-border-b gl-border-section gl-p-4" data-testid="skillguard-summary">
      <div class="gl-flex gl-h-3 gl-overflow-hidden gl-rounded-pill gl-bg-strong">
        <div
          v-for="segment in riskBarSegments"
          :key="segment.key"
          v-gl-tooltip="segment.label"
          :class="`severity-bg-${segment.key}`"
          :style="segment.style"
          :aria-label="segment.label"
          role="img"
          tabindex="0"
          :data-testid="`risk-bar-${segment.key}`"
        ></div>
      </div>
      <div class="gl-mt-3 gl-flex gl-items-center gl-justify-between gl-gap-3 gl-text-sm">
        <span data-testid="severity-counts">{{ countsLabel }}</span>
        <span class="gl-shrink-0 gl-text-subtle" data-testid="total-flagged">{{ totalLabel }}</span>
      </div>
    </li>

    <li
      v-for="skill in skills"
      :key="skill.id"
      class="gl-border-b gl-border-section last:gl-border-b-0"
    >
      <gl-link
        v-gl-tooltip="skill.tooltip"
        :href="skill.href"
        class="gl-flex gl-items-center gl-justify-between gl-gap-3 gl-p-4 gl-text-default hover:gl-bg-strong hover:gl-no-underline"
        data-testid="skillguard-row"
        data-event-tracking="click_card_link_on_ai_governance_dashboard"
        data-event-label="skillguard"
        data-event-property="row"
        @click="openSkill($event, skill)"
      >
        <span class="gl-flex gl-min-w-0 gl-items-center gl-gap-3">
          <gl-icon
            :name="`severity-${skill.severity}`"
            :size="12"
            :class="`gl-shrink-0 severity-text-${skill.severity}`"
            :aria-label="skill.severityLabel"
            data-testid="skill-severity-icon"
          />
          <span class="gl-truncate gl-font-bold" data-testid="skill-name">{{ skill.name }}</span>
        </span>
        <span class="gl-flex gl-shrink-0 gl-items-center gl-gap-2 gl-text-sm gl-text-subtle">
          <span data-testid="skill-project">{{ skill.projectName }}</span>
          <gl-icon name="chevron-right" />
        </span>
      </gl-link>
    </li>
  </dashboard-list-card>
</template>
