<script>
import {
  GlBadge,
  GlButton,
  GlIcon,
  GlLink,
  GlPopover,
  GlSkeletonLoader,
  GlSprintf,
  GlTooltip,
  GlTruncate,
} from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { BV_HIDE_POPOVER } from '~/lib/utils/constants';
import { n__, s__ } from '~/locale';
import { projectSecurityConfigurationPath } from '~/lib/utils/path_helpers/project';
import { TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE } from '~/security_configuration/constants';
import {
  FLOW_STATUS_UNAVAILABLE,
  TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP,
  TRIAGE_CAPABILITY_STATUS_UNAVAILABLE,
  TRIAGE_PRESET_CAPABILITIES,
  TRIAGE_RUN_MODE_LABELS,
  TRIAGE_RUN_MODE_MANUAL,
} from 'ee/security_configuration/constants';
import {
  isOffForGroup,
  isTriagePreset,
} from 'ee/security_configuration/components/scan_profiles/utils';
import { TOOL_NOT_ENABLED, TRIAGE_CAPABILITY_ANALYZER_TYPES } from '../constants';
import { isSubGroup } from '../utils';
import ProjectSecurityScanProfilesQuery from '../graphql/project_security_scan_profiles.query.graphql';
import GroupCapabilitiesIndicator from './group_capabilities_indicator.vue';

const NO_RUN_MODE_LABEL = '\u2013';

export default {
  name: 'CapabilitiesCell',
  components: {
    GlBadge,
    GlButton,
    GlIcon,
    GlLink,
    GlPopover,
    GlSkeletonLoader,
    GlSprintf,
    GlTooltip,
    GlTruncate,
    GroupCapabilitiesIndicator,
  },
  inject: {
    canApplyProfiles: {},
    canAdminRootGroup: { default: false },
    duoSettingsPath: { default: '' },
    groupOwnersPath: { default: '' },
  },
  props: {
    item: {
      type: Object,
      required: true,
    },
    hideProfileActions: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['open-triage-drawer'],
  data() {
    return {
      popoverShown: false,
      securityScanProfiles: [],
    };
  },
  apollo: {
    securityScanProfiles: {
      query: ProjectSecurityScanProfilesQuery,
      variables() {
        return { fullPath: this.item.fullPath };
      },
      fetchPolicy: 'cache-and-network',
      skip() {
        return !this.hasEnabledCapability || !this.popoverShown;
      },
      update: (data) => data.project?.securityScanProfiles || [],
      error(error) {
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isSubGroup() {
      return isSubGroup(this.item);
    },
    badgeId() {
      return `capabilities-${this.item.fullPath.replaceAll('/', '-')}`;
    },
    coverage() {
      return this.item.triageAndRemediationCoverage?.capabilities || [];
    },
    enabledCapabilities() {
      return TRIAGE_PRESET_CAPABILITIES.map(({ triggerType }) =>
        this.coverage.find((entry) => entry.triggerType === triggerType && entry.enabled),
      ).filter(Boolean);
    },
    hasEnabledCapability() {
      return this.enabledCapabilities.length > 0;
    },
    isEnabled() {
      return this.enabledCapabilities.some((capability) => !isOffForGroup(capability));
    },
    allEnabledOffForGroup() {
      return this.hasEnabledCapability && !this.isEnabled;
    },
    isDuoOff() {
      return this.item.duoFeaturesEnabled === false;
    },
    runnableCapabilities() {
      return this.enabledCapabilities.filter(
        (capability) => !isOffForGroup(capability) && !this.isScannerOff(capability),
      );
    },
    hasError() {
      return (
        this.runnableCapabilities.length > 0 &&
        this.runnableCapabilities.every((capability) => this.isBlocked(capability))
      );
    },
    needsAttention() {
      return (
        this.isEnabled &&
        (this.runnableCapabilities.some((capability) => this.isBlocked(capability)) ||
          this.enabledCapabilities.some(
            (capability) => !isOffForGroup(capability) && this.isScannerOff(capability),
          ))
      );
    },
    badgeLabel() {
      if (this.hasError) return this.$options.i18n.error;
      if (this.needsAttention) return this.$options.i18n.needsAttention;
      return this.isEnabled ? this.$options.i18n.enabled : this.$options.i18n.notEnabled;
    },
    badgeStyling() {
      if (this.hasError) {
        return { variant: 'danger', class: 'gl-border-transparent' };
      }
      if (this.needsAttention) {
        return { variant: 'warning', class: 'gl-border-transparent' };
      }
      if (this.isEnabled) {
        return { variant: 'success', class: 'gl-border-transparent' };
      }
      return {
        variant: 'neutral',
        class: '!gl-bg-default !gl-text-neutral-600 gl-border-gray-200 gl-border-dashed',
      };
    },
    isProfileLoading() {
      return this.$apollo.queries.securityScanProfiles.loading;
    },
    triageProfile() {
      return this.securityScanProfiles.find(isTriagePreset);
    },
    profileName() {
      return this.triageProfile?.name;
    },
    manageConfigurationHref() {
      return projectSecurityConfigurationPath(this.item.fullPath, {
        tab: TRIAGE_AND_REMEDIATION_TAB_QUERY_VALUE,
      });
    },
    capabilityRows() {
      return TRIAGE_PRESET_CAPABILITIES.map(({ triggerType, title }) => {
        const capability = this.coverage.find((entry) => entry.triggerType === triggerType);
        return {
          triggerType,
          title,
          ...this.capabilityStatus(capability),
        };
      });
    },
  },
  methods: {
    isBlocked(capability) {
      return this.isDuoOff || capability.flowStatus === FLOW_STATUS_UNAVAILABLE;
    },
    capabilityStatus(capability) {
      const { i18n } = this.$options;
      const bold = 'gl-font-bold';
      const mutedNoWrap = 'gl-text-subtle gl-whitespace-nowrap';

      if (!capability?.enabled) {
        return {
          label: i18n.off,
          tooltip: i18n.offTooltip,
          textClass: bold,
          testId: 'run-mode-status',
        };
      }
      if (isOffForGroup(capability)) {
        return {
          ...this.$options.offForGroupStatus,
          tooltip: i18n.offForGroupTooltip,
          textClass: bold,
          testId: 'off-for-group-status',
        };
      }
      if (this.isScannerOff(capability)) {
        return {
          label: i18n.scannerNotEnabled,
          icon: 'clear',
          variant: 'subtle',
          tooltip: i18n.scannerNotEnabledTooltip,
          textClass: mutedNoWrap,
          testId: 'scanner-off-status',
        };
      }
      if (this.isBlocked(capability)) {
        return {
          ...this.$options.unavailableStatus,
          tooltip: this.isDuoOff ? i18n.duoOffTooltip : i18n.flowUnavailableTooltip,
          textClass: `${bold} gl-whitespace-nowrap`,
          testId: 'unavailable-status',
        };
      }

      const runMode = capability.runMode ?? 'AUTO';
      const label = TRIAGE_RUN_MODE_LABELS[runMode];
      return {
        label: label ?? NO_RUN_MODE_LABEL,
        tooltip: i18n.runModeTooltips[runMode] ?? i18n.noRunModeTooltip,
        textClass: label ? bold : 'gl-text-subtle',
        testId: label ? 'run-mode-status' : 'no-run-mode-status',
      };
    },
    statusId({ triggerType }) {
      return `${this.badgeId}-status-${triggerType}`;
    },
    isScannerOff({ triggerType }) {
      const analyzerTypes = TRIAGE_CAPABILITY_ANALYZER_TYPES[triggerType];
      if (!analyzerTypes) return false;

      return !(this.item.analyzerStatuses ?? []).some(
        ({ analyzerType, status }) =>
          analyzerTypes.includes(analyzerType) && status !== TOOL_NOT_ENABLED,
      );
    },
    openTriageDrawer() {
      this.$root.$emit(BV_HIDE_POPOVER, this.badgeId);
      this.$emit('open-triage-drawer', {
        project: this.item,
        presetId: this.triageProfile?.id ?? '',
      });
    },
  },
  offForGroupStatus: TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP,
  unavailableStatus: TRIAGE_CAPABILITY_STATUS_UNAVAILABLE,
  i18n: {
    name: s__('SecurityInventory|Automated Triage and Remediation'),
    enabled: s__('SecurityInventory|Automated Triage and Remediation enabled'),
    notEnabled: s__('SecurityInventory|Automated Triage and Remediation not enabled'),
    needsAttention: s__('SecurityInventory|Automated Triage and Remediation needs attention'),
    error: s__('SecurityInventory|Automated Triage and Remediation error'),
    duoOffTooltip: s__('SecurityInventory|GitLab Duo is turned off for this project.'),
    flowUnavailableTooltip: s__(
      'SecurityInventory|The flow behind this capability is not available for the group.',
    ),
    scannerNotEnabled: s__('SecurityInventory|Scanner not enabled'),
    offTooltip: s__('SecurityInventory|This capability is not turned on in the applied profile.'),
    offForGroupTooltip: s__('SecurityInventory|This capability is turned off for the group.'),
    runModeTooltips: {
      AUTO: s__('SecurityInventory|This capability runs automatically.'),
      [TRIAGE_RUN_MODE_MANUAL]: s__(
        'SecurityInventory|This capability runs only when someone starts it.',
      ),
    },
    noRunModeTooltip: s__('SecurityInventory|No run mode is available for this capability.'),
    scannerNotEnabledTooltip: s__(
      'SecurityInventory|The scanner this capability relies on is not enabled for this project.',
    ),
    notEnabledDescription: s__(
      "SecurityInventory|Automated Triage and Remediation isn't acting on vulnerabilities in this project. Apply a profile to turn it on.",
    ),
    profile: s__('SecurityInventory|Profile'),
    off: s__('SecurityInventory|Off'),
    askGroupOwner: (count) =>
      n__(
        'SecurityInventory|Ask a %{linkStart}group Owner%{linkEnd} to turn it on.',
        'SecurityInventory|Ask a %{linkStart}group Owner%{linkEnd} to turn them on.',
        count,
      ),
    turnOnInDuoSettings: (count) =>
      n__(
        'SecurityInventory|Turn it on in GitLab Duo settings',
        'SecurityInventory|Turn them on in GitLab Duo settings',
        count,
      ),
  },
};
</script>

<template>
  <group-capabilities-indicator v-if="isSubGroup" :item="item" />
  <div v-else :id="`${badgeId}-container`">
    <gl-badge
      :id="badgeId"
      tag="button"
      type="button"
      v-bind="badgeStyling"
      :aria-label="badgeLabel"
      class="gl-border gl-max-w-18 gl-text-xs gl-font-bold focus-visible:gl-focus"
      data-testid="capabilities-badge"
    >
      <gl-truncate :text="$options.i18n.name" />
    </gl-badge>
    <gl-popover
      :target="badgeId"
      :container="`${badgeId}-container`"
      placement="top"
      :title="$options.i18n.name"
      :css-classes="hasEnabledCapability ? ['gl-max-w-48'] : []"
      @show="popoverShown = true"
      @hidden="popoverShown = false"
    >
      <div v-if="hasEnabledCapability" class="gl-flex gl-flex-col gl-gap-3">
        <div
          v-if="isProfileLoading || profileName"
          class="gl-border-b gl-flex gl-items-start gl-gap-5 gl-pb-3"
          data-testid="profile-row"
        >
          <span class="gl-shrink-0">{{ $options.i18n.profile }}</span>
          <gl-skeleton-loader v-if="isProfileLoading" :width="120" :lines="1" equal-width-lines />
          <gl-truncate v-else :text="profileName" class="gl-min-w-0 gl-font-bold" with-tooltip />
        </div>
        <!-- eslint-disable-next-line tailwindcss/no-arbitrary-value -->
        <div class="gl-grid gl-grid-cols-[auto_1fr] gl-items-start gl-gap-x-5 gl-gap-y-2">
          <ul class="gl-contents gl-list-none">
            <li
              v-for="row in capabilityRows"
              :key="row.triggerType"
              class="gl-contents"
              data-testid="capability-row"
            >
              <span>{{ row.title }}</span>
              <span
                :id="statusId(row)"
                tabindex="0"
                class="gl-flex gl-items-center gl-gap-2 focus-visible:gl-focus"
                :class="row.textClass"
                :data-testid="row.testId"
              >
                <gl-icon v-if="row.icon" :name="row.icon" :variant="row.variant" />
                {{ row.label }}
              </span>
              <gl-tooltip :target="statusId(row)">{{ row.tooltip }}</gl-tooltip>
            </li>
          </ul>
        </div>
        <p v-if="allEnabledOffForGroup" class="gl-mb-0" data-testid="off-for-group-footer">
          <gl-link
            v-if="canAdminRootGroup && duoSettingsPath"
            :href="duoSettingsPath"
            data-testid="duo-settings-link"
          >
            {{ $options.i18n.turnOnInDuoSettings(enabledCapabilities.length) }}
          </gl-link>
          <gl-sprintf
            v-else-if="!canAdminRootGroup"
            :message="$options.i18n.askGroupOwner(enabledCapabilities.length)"
          >
            <template #link="{ content }">
              <gl-link :href="groupOwnersPath" data-testid="group-owners-link">{{
                content
              }}</gl-link>
            </template>
          </gl-sprintf>
        </p>
        <div v-if="canApplyProfiles" class="gl-flex gl-flex-wrap gl-gap-2">
          <gl-button
            v-if="!hideProfileActions"
            variant="confirm"
            size="small"
            :loading="isProfileLoading"
            class="gl-grow"
            data-testid="change-profile-button"
            @click="openTriageDrawer"
          >
            {{ s__('SecurityInventory|Change profile') }}
          </gl-button>
          <gl-button
            :href="manageConfigurationHref"
            size="small"
            class="gl-grow"
            data-testid="manage-configuration-button"
          >
            {{ s__('SecurityInventory|Manage configuration') }}
          </gl-button>
        </div>
      </div>
      <div v-else class="gl-flex gl-flex-col gl-gap-3">
        <p class="gl-mb-0" data-testid="not-enabled-description">
          {{ $options.i18n.notEnabledDescription }}
        </p>
        <gl-button
          v-if="canApplyProfiles && !hideProfileActions"
          block
          data-testid="apply-profile-button"
          @click="openTriageDrawer"
        >
          {{ s__('SecurityInventory|Apply profile') }}
        </gl-button>
      </div>
    </gl-popover>
  </div>
</template>
