<script>
import {
  GlAlert,
  GlBadge,
  GlButton,
  GlIcon,
  GlLink,
  GlPopover,
  GlSprintf,
  GlToggle,
  GlTooltipDirective,
} from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { __, n__, s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import glFeatureFlagMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { SEVERITY_LEVELS } from 'ee/security_dashboard/constants';
import groupTriageAndRemediationFlowStatusesQuery from 'ee/security_configuration/graphql/scan_profiles/group_triage_and_remediation_flow_statuses.query.graphql';
import {
  SAST_VULNERABILITY_RESOLUTION,
  SBOM_INGESTED,
  SCAN_PROFILE_ENABLED_TOGGLE_STYLE,
  TRIAGE_CAPABILITY_DETAILS,
  TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP,
  TRIAGE_CWE_TRIGGER_TYPES,
  TRIAGE_DEPENDENCY_SEVERITY_FLOOR,
  TRIAGE_EDITABLE_TRIGGER_TYPES,
  TRIAGE_FALSE_POSITIVE_CONFIDENCE_LABELS,
  TRIAGE_FALSE_POSITIVE_UNSET_LABEL,
  TRIAGE_PRESET_CAPABILITY_GROUPS,
  TRIAGE_RUN_MODE_HIDDEN_TRIGGER_TYPES,
  TRIAGE_RUN_MODE_LABELS,
  TRIAGE_SEVERITY_ORDER,
  TRIAGE_UPGRADE_POLICIES,
  TRIAGE_UPGRADE_POLICY_HELP,
  TRIAGE_VULNERABILITY_CONTEXT_GROUP,
} from 'ee/security_configuration/constants';
import {
  isOffForGroup,
  openMergeRequestsLabel,
  severityScopesFor,
  triggerConfiguration,
} from './utils';
import TriageCapabilitySettings from './triage_capability_settings.vue';

export default {
  name: 'TriagePresetCapabilities',
  components: {
    CrudComponent,
    GlAlert,
    GlBadge,
    GlButton,
    GlIcon,
    GlLink,
    GlPopover,
    GlSprintf,
    GlToggle,
    TriageCapabilitySettings,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glFeatureFlagMixin()],
  inject: {
    groupFullPath: { default: '' },
    rootGroupName: { default: '' },
    duoSettingsPath: { default: null },
    groupOwnersPath: { default: '' },
  },
  props: {
    triggers: {
      type: Array,
      required: true,
    },
    triggerSettings: {
      type: Array,
      required: false,
      default: () => [],
    },
    editable: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['toggle', 'update-setting'],
  data() {
    return {
      helpTargetIdPrefix: uniqueId('triage-preset-capability-help-'),
      flowStatuses: [],
      expandedTriggerTypes: [],
    };
  },
  apollo: {
    flowStatuses: {
      query: groupTriageAndRemediationFlowStatusesQuery,
      skip() {
        return !this.groupFullPath;
      },
      variables() {
        return { fullPath: this.groupFullPath };
      },
      update(data) {
        return data?.group?.triageAndRemediationFlowStatuses ?? [];
      },
      error(error) {
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    availableGroups() {
      return this.glFeatures.vulnerabilityContextProfileTrigger
        ? [TRIAGE_VULNERABILITY_CONTEXT_GROUP, ...TRIAGE_PRESET_CAPABILITY_GROUPS]
        : TRIAGE_PRESET_CAPABILITY_GROUPS;
    },
    capabilityGroups() {
      const groups = this.availableGroups;

      return groups
        .map((group) => ({
          ...group,
          capabilities: group.capabilities
            .filter(({ triggerType }) => this.editable || this.triggers.includes(triggerType))
            .map((capability) => {
              const isEnabled = this.triggers.includes(capability.triggerType);
              const flowStatus = this.flowStatuses.find(
                ({ triggerType }) => triggerType === capability.triggerType,
              );

              return {
                ...capability,
                ...TRIAGE_CAPABILITY_DETAILS[capability.triggerType],
                isEnabled,
                isConfigurable:
                  this.editable && TRIAGE_EDITABLE_TRIGGER_TYPES.includes(capability.triggerType),
                isOffForGroup: isEnabled && isOffForGroup(flowStatus),
                flowName: flowStatus?.flowName,
                summary: this.capabilitySummary(
                  capability.triggerType,
                  triggerConfiguration(this.triggerSettings, capability.triggerType),
                ),
              };
            }),
        }))
        .filter((group) => group.capabilities.length);
    },
    visibleCapabilities() {
      return this.capabilityGroups.flatMap(({ capabilities }) => capabilities);
    },
    offCapabilities() {
      return this.visibleCapabilities.filter((capability) => capability.isOffForGroup);
    },
    offCapabilitiesAlertTitle() {
      return sprintf(
        s__('ScanProfiles|Some capabilities are off for %{groupName}'),
        { groupName: this.rootGroupName },
        false,
      );
    },
    allExpanded() {
      return (
        this.visibleCapabilities.length > 0 &&
        this.visibleCapabilities.every((capability) => this.isExpanded(capability))
      );
    },
  },
  methods: {
    severityChips(severityLevel) {
      // The severity level is a floor: it covers that level and everything above it.
      return TRIAGE_SEVERITY_ORDER.slice(0, TRIAGE_SEVERITY_ORDER.indexOf(severityLevel) + 1).map(
        (level) => ({
          level: level.toLowerCase(),
          label: SEVERITY_LEVELS[level.toLowerCase()],
        }),
      );
    },
    severitySetting(triggerType, severityLevel) {
      return {
        label: __('Severity'),
        value: severityScopesFor(triggerType)[severityLevel],
        severities: this.severityChips(
          (triggerType === SBOM_INGESTED && TRIAGE_DEPENDENCY_SEVERITY_FLOOR[severityLevel]) ||
            severityLevel,
        ),
      };
    },
    capabilitySettings(triggerType, configuration) {
      if (triggerType === SBOM_INGESTED) {
        const { severityLevel, upgradePolicy, openMergeRequestsLimit, cooldown, runnerTags } =
          configuration;

        return [
          this.severitySetting(triggerType, severityLevel),
          {
            label: s__('ScanProfiles|Upgrade policy'),
            value: TRIAGE_UPGRADE_POLICIES[upgradePolicy],
          },
          {
            label: s__('ScanProfiles|Cooldown'),
            value: cooldown ? n__('%d day', '%d days', cooldown) : s__('ScanProfiles|No cooldown'),
            help: s__(
              'ScanProfiles|Minimum number of days after a package is released before it can be used.',
            ),
            inSummary: false,
          },
          {
            label: s__('ScanProfiles|Open merge requests'),
            value: openMergeRequestsLabel(openMergeRequestsLimit),
          },
          {
            label: s__('ScanProfiles|Runner tags'),
            value: runnerTags?.length ? runnerTags.join(', ') : s__('ScanProfiles|None'),
            help: s__('ScanProfiles|Runs the update jobs on runners with these tags.'),
            inSummary: false,
          },
        ];
      }

      const settings = [this.severitySetting(triggerType, configuration.severityLevel)];

      if (!TRIAGE_RUN_MODE_HIDDEN_TRIGGER_TYPES.includes(triggerType)) {
        settings.push({
          label: s__('ScanProfiles|Run mode'),
          value: TRIAGE_RUN_MODE_LABELS[configuration.runMode],
        });
      }

      if (TRIAGE_CWE_TRIGGER_TYPES.includes(triggerType)) {
        settings.push({
          label: s__('ScanProfiles|CWE class targeting'),
          value: configuration.cweClasses?.length
            ? configuration.cweClasses.join(', ')
            : s__('ScanProfiles|All CWE classes'),
          inSummary: false,
        });
      }

      if (triggerType === SAST_VULNERABILITY_RESOLUTION) {
        settings.push({
          label: s__('ScanProfiles|False-positive assessment'),
          value:
            TRIAGE_FALSE_POSITIVE_CONFIDENCE_LABELS[configuration.falsePositiveConfidence] ||
            TRIAGE_FALSE_POSITIVE_UNSET_LABEL,
          help: s__('ScanProfiles|Only findings with this false-positive assessment are resolved.'),
          inSummary: false,
        });
      }

      return settings;
    },
    capabilitySummary(triggerType, configuration) {
      if (!configuration) return null;

      const settings = this.capabilitySettings(triggerType, configuration);

      return {
        settings,
        text: settings
          .filter(({ inSummary }) => inSummary !== false)
          .map(({ value }) => value)
          .join(' · '),
        helpText:
          triggerType === SBOM_INGESTED && configuration.upgradePolicy !== 'MAJOR'
            ? TRIAGE_UPGRADE_POLICY_HELP
            : '',
      };
    },
    isExpanded({ triggerType }) {
      return this.expandedTriggerTypes.includes(triggerType);
    },
    toggleCapability({ triggerType }) {
      this.expandedTriggerTypes = this.expandedTriggerTypes.includes(triggerType)
        ? this.expandedTriggerTypes.filter((type) => type !== triggerType)
        : [...this.expandedTriggerTypes, triggerType];
    },
    toggleAll() {
      this.expandedTriggerTypes = this.allExpanded
        ? []
        : this.visibleCapabilities.map(({ triggerType }) => triggerType);
    },
    configurationFor({ triggerType }) {
      return triggerConfiguration(this.triggerSettings, triggerType) ?? null;
    },
    detailsId({ triggerType }) {
      return `${this.helpTargetIdPrefix}-details-${triggerType}`;
    },
    toggleLabel(capability) {
      return sprintf(
        this.isExpanded(capability)
          ? s__('ScanProfiles|Collapse %{capability}')
          : s__('ScanProfiles|Expand %{capability}'),
        { capability: capability.title },
      );
    },
    capabilityHelp({ description, note }) {
      return `${description} ${note}`;
    },
    settingHelpLabel({ label }) {
      return this.helpLabel({ title: label });
    },
    offForGroupBadgeId({ triggerType }) {
      return `${this.helpTargetIdPrefix}-off-for-group-${triggerType}`;
    },
    helpLabel({ title }) {
      return sprintf(s__('ScanProfiles|About %{capability}'), { capability: title });
    },
  },
  SCAN_PROFILE_ENABLED_TOGGLE_STYLE,
  TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP,
};
</script>

<template>
  <crud-component
    :title="s__('ScanProfiles|Capabilities')"
    :description="s__('ScanProfiles|What this profile turns on, and when each one runs.')"
    class="!gl-bg-transparent !gl-px-0"
    data-testid="capabilities-section"
  >
    <template #actions>
      <gl-button
        v-if="visibleCapabilities.length"
        size="small"
        data-testid="expand-all-button"
        @click="toggleAll"
      >
        {{ allExpanded ? __('Collapse all') : __('Expand all') }}
      </gl-button>
    </template>
    <div class="gl-flex gl-flex-col gl-gap-5">
      <gl-alert
        v-if="offCapabilities.length"
        variant="info"
        :title="offCapabilitiesAlertTitle"
        :dismissible="false"
        data-testid="off-for-group-alert"
      >
        <ul class="gl-m-0 gl-pl-5">
          <li
            v-for="capability in offCapabilities"
            :key="capability.triggerType"
            data-testid="off-for-group-capability"
          >
            <gl-sprintf
              v-if="duoSettingsPath"
              :message="
                capability.flowName
                  ? s__(
                      'ScanProfiles|%{capability}: turn on %{flowName} in %{linkStart}GitLab Duo settings%{linkEnd}.',
                    )
                  : s__(
                      'ScanProfiles|%{capability}: turn it on in %{linkStart}GitLab Duo settings%{linkEnd}.',
                    )
              "
            >
              <template #capability>
                <strong>{{ capability.title }}</strong>
              </template>
              <template #flowName>{{ capability.flowName }}</template>
              <template #link="{ content }">
                <gl-link :href="duoSettingsPath" data-testid="duo-settings-link">{{
                  content
                }}</gl-link>
              </template>
            </gl-sprintf>
            <gl-sprintf
              v-else
              :message="
                capability.flowName
                  ? s__(
                      'ScanProfiles|%{capability}: ask a %{linkStart}group Owner%{linkEnd} to turn on %{flowName}.',
                    )
                  : s__(
                      'ScanProfiles|%{capability}: ask a %{linkStart}group Owner%{linkEnd} to turn it on.',
                    )
              "
            >
              <template #capability>
                <strong>{{ capability.title }}</strong>
              </template>
              <template #flowName>{{ capability.flowName }}</template>
              <template #link="{ content }">
                <gl-link :href="groupOwnersPath" data-testid="group-owners-link">{{
                  content
                }}</gl-link>
              </template>
            </gl-sprintf>
          </li>
        </ul>
      </gl-alert>
      <section v-for="group in capabilityGroups" :key="group.title" data-testid="capability-group">
        <h4 class="gl-heading-4 gl-mb-3">{{ group.title }}</h4>
        <ul class="gl-m-0 gl-flex gl-list-none gl-flex-col gl-gap-3 gl-p-0">
          <li
            v-for="capability in group.capabilities"
            :key="capability.triggerType"
            class="gl-rounded-xl gl-bg-strong gl-p-2"
            :data-testid="`capability-${capability.triggerType}`"
          >
            <div class="gl-flex gl-items-center gl-gap-3 gl-px-3 gl-pt-2">
              <gl-icon :name="capability.icon" :size="16" class="gl-shrink-0" />
              <div class="gl-flex gl-grow gl-items-center gl-gap-2">
                <h5 class="gl-heading-5 gl-mb-0">{{ capability.title }}</h5>
                <gl-icon
                  v-gl-tooltip="capabilityHelp(capability)"
                  name="information-o"
                  variant="info"
                  :size="16"
                  tabindex="0"
                  :aria-label="helpLabel(capability)"
                  data-testid="capability-info-icon"
                />
              </div>
              <template v-if="capability.isOffForGroup">
                <gl-badge
                  :id="offForGroupBadgeId(capability)"
                  tag="button"
                  type="button"
                  :variant="$options.TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP.variant"
                  :icon="$options.TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP.icon"
                  class="gl-border-0 focus-visible:gl-focus"
                  data-testid="off-for-group-badge"
                >
                  {{ $options.TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP.label }}
                </gl-badge>
                <gl-popover
                  :target="offForGroupBadgeId(capability)"
                  placement="top"
                  :title="$options.TRIAGE_CAPABILITY_STATUS_OFF_FOR_GROUP.label"
                  data-testid="off-for-group-popover"
                >
                  <gl-sprintf
                    :message="
                      s__(
                        `ScanProfiles|On in this profile, but off for %{groupName}, so it doesn't run.`,
                      )
                    "
                  >
                    <template #groupName>{{ rootGroupName }}</template>
                  </gl-sprintf>
                </gl-popover>
              </template>
              <gl-toggle
                v-if="editable"
                :value="capability.isEnabled"
                :label="capability.title"
                label-position="hidden"
                class="gl-self-center"
                :style="$options.SCAN_PROFILE_ENABLED_TOGGLE_STYLE"
                :data-testid="`capability-enabled-toggle-${capability.triggerType}`"
                @change="$emit('toggle', { triggerType: capability.triggerType, enabled: $event })"
              />
              <gl-button
                category="tertiary"
                size="small"
                :icon="isExpanded(capability) ? 'chevron-up' : 'chevron-down'"
                :aria-label="toggleLabel(capability)"
                :aria-expanded="String(isExpanded(capability))"
                :aria-controls="detailsId(capability)"
                data-testid="capability-toggle"
                @click="toggleCapability(capability)"
              />
            </div>
            <div v-if="capability.summary" class="gl-flex gl-flex-col gl-gap-1 gl-px-3 gl-pb-2">
              <p class="gl-mb-0 gl-text-subtle" data-testid="capability-summary">
                {{ capability.summary.text }}
              </p>
              <p
                v-if="capability.summary.helpText"
                class="gl-mb-0 gl-text-sm gl-text-subtle"
                data-testid="capability-help"
              >
                {{ capability.summary.helpText }}
              </p>
            </div>
            <div
              v-show="isExpanded(capability)"
              :id="detailsId(capability)"
              class="gl-mt-2 gl-rounded-lg gl-bg-default gl-px-5"
              data-testid="capability-details"
            >
              <triage-capability-settings
                v-if="capability.isConfigurable"
                :trigger-type="capability.triggerType"
                :configuration="configurationFor(capability)"
                :disabled="!capability.isEnabled"
                @change="
                  $emit('update-setting', { triggerType: capability.triggerType, ...$event })
                "
              />
              <dl v-else-if="capability.summary" class="gl-m-0">
                <div
                  v-for="setting in capability.summary.settings"
                  :key="setting.label"
                  class="gl-border-b gl-flex gl-items-center gl-gap-3 gl-py-4 last:gl-border-b-0"
                >
                  <dt class="gl-flex gl-w-2/5 gl-shrink-0 gl-items-center gl-gap-1 gl-font-bold">
                    <span class="gl-whitespace-nowrap" data-testid="setting-label">{{
                      setting.label
                    }}</span>
                    <gl-icon
                      v-if="setting.help"
                      v-gl-tooltip="setting.help"
                      name="information-o"
                      variant="info"
                      :size="16"
                      tabindex="0"
                      :aria-label="settingHelpLabel(setting)"
                      data-testid="setting-help-icon"
                    />
                  </dt>
                  <dd
                    class="gl-m-0 gl-flex gl-flex-1 gl-flex-wrap gl-gap-2"
                    data-testid="capability-setting"
                  >
                    <template v-if="setting.severities">
                      <span
                        v-for="severity in setting.severities"
                        :key="severity.level"
                        :class="`severity-bg-${severity.level}`"
                        class="gl-rounded-full gl-px-3 gl-py-1 gl-text-sm gl-font-bold gl-text-feedback-strong"
                        data-testid="capability-severity"
                        >{{ severity.label }}</span
                      >
                    </template>
                    <template v-else>{{ setting.value }}</template>
                  </dd>
                </div>
              </dl>
              <p v-else class="gl-m-0 gl-py-4 gl-text-subtle" data-testid="capability-no-settings">
                {{ s__('ScanProfiles|No settings configured.') }}
              </p>
            </div>
          </li>
        </ul>
      </section>
    </div>
  </crud-component>
</template>
