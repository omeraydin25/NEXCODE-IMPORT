<script>
import {
  GlCollapsibleListbox,
  GlFormGroup,
  GlFormRadio,
  GlFormRadioGroup,
  GlToken,
  GlTooltipDirective,
} from '@gitlab/ui';
import { n__, s__ } from '~/locale';
import { SEVERITY_LEVELS } from 'ee/security_dashboard/constants';
import {
  SAST_VULNERABILITY_RESOLUTION,
  SBOM_INGESTED,
  TRIAGE_CWE_CLASSES,
  TRIAGE_CWE_TRIGGER_TYPES,
  TRIAGE_DEPENDENCY_SEVERITY_FLOOR,
  TRIAGE_DEPENDENCY_SEVERITY_ORDER,
  TRIAGE_FALSE_POSITIVE_OPTIONS,
  TRIAGE_RUN_MODE_DESCRIPTIONS,
  TRIAGE_RUN_MODE_HIDDEN_TRIGGER_TYPES,
  TRIAGE_RUN_MODE_LABELS,
  TRIAGE_SEVERITY_ORDER,
} from 'ee/security_configuration/constants';
import { effectiveTriageConfiguration, triageSettingErrors } from './utils';
import TriageDependencySettings from './triage_dependency_settings.vue';

export default {
  name: 'TriageCapabilitySettings',
  components: {
    GlCollapsibleListbox,
    GlFormGroup,
    GlFormRadio,
    GlFormRadioGroup,
    GlToken,
    TriageDependencySettings,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    triggerType: {
      type: String,
      required: true,
    },
    configuration: {
      type: Object,
      required: false,
      default: null,
    },
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  computed: {
    disabledTooltip() {
      return this.disabled
        ? s__('ScanProfiles|Turn on this capability to change these settings.')
        : '';
    },
    settings() {
      return effectiveTriageConfiguration(this.triggerType, this.configuration);
    },
    errors() {
      return triageSettingErrors(this.triggerType, this.configuration);
    },
    isDependency() {
      return this.triggerType === SBOM_INGESTED;
    },
    severityLevels() {
      return this.isDependency ? TRIAGE_DEPENDENCY_SEVERITY_ORDER : TRIAGE_SEVERITY_ORDER;
    },
    severityFloor() {
      const { severityLevel } = this.settings;

      return (
        (this.isDependency && TRIAGE_DEPENDENCY_SEVERITY_FLOOR[severityLevel]) || severityLevel
      );
    },
    severityChips() {
      const floorIndex = this.severityLevels.indexOf(this.severityFloor);

      return this.severityLevels.map((level, index) => ({
        level,
        label: SEVERITY_LEVELS[level.toLowerCase()],
        covered: index <= floorIndex,
      }));
    },
    hasRunMode() {
      return !TRIAGE_RUN_MODE_HIDDEN_TRIGGER_TYPES.includes(this.triggerType);
    },
    hasCweClasses() {
      return TRIAGE_CWE_TRIGGER_TYPES.includes(this.triggerType);
    },
    hasFalsePositiveAssessment() {
      return this.triggerType === SAST_VULNERABILITY_RESOLUTION;
    },
    selectedCweClasses() {
      return this.settings.cweClasses ?? [];
    },
    cweItems() {
      // A stored class outside the catalog stays visible, so it can be removed.
      const classes = [
        ...new Set([...Object.keys(TRIAGE_CWE_CLASSES), ...this.selectedCweClasses]),
      ];

      return classes.map((value) => ({ value, text: this.cweText(value) }));
    },
    cweToggleText() {
      const count = this.selectedCweClasses.length;

      return count
        ? n__('ScanProfiles|%d CWE class selected', 'ScanProfiles|%d CWE classes selected', count)
        : s__('ScanProfiles|All CWE classes');
    },
    runModeOptions() {
      return Object.entries(TRIAGE_RUN_MODE_LABELS).map(([value, text]) => ({
        value,
        text,
        description: TRIAGE_RUN_MODE_DESCRIPTIONS[value],
      }));
    },
  },
  methods: {
    cweText(value) {
      return TRIAGE_CWE_CLASSES[value] ? `${value} · ${TRIAGE_CWE_CLASSES[value]}` : value;
    },
    selectSeverity({ level, covered }) {
      // Turning off the lowest covered level raises the floor one step. Critical always stays on.
      const index = this.severityLevels.indexOf(level);
      const isFloor = covered && level === this.severityFloor;
      const severityLevel = isFloor ? this.severityLevels[Math.max(index - 1, 0)] : level;

      this.$emit('change', { key: 'severityLevel', value: severityLevel });
    },
    selectFalsePositiveConfidence(value) {
      this.$emit('change', { key: 'falsePositiveConfidence', value: value || null });
    },
    removeCweClass(value) {
      this.$emit('change', {
        key: 'cweClasses',
        value: this.selectedCweClasses.filter((cwe) => cwe !== value),
      });
    },
  },
  TRIAGE_FALSE_POSITIVE_OPTIONS,
};
</script>

<template>
  <div v-gl-tooltip :title="disabledTooltip" class="gl-py-4" data-testid="capability-settings">
    <gl-form-group
      :label="__('Severity')"
      :description="
        s__('ScanProfiles|The lowest severity this acts on. Everything above it is included.')
      "
    >
      <div
        class="gl-flex gl-flex-wrap gl-gap-2"
        :class="{ 'gl-cursor-not-allowed': disabled }"
        role="group"
        :aria-label="__('Severity')"
      >
        <button
          v-for="chip in severityChips"
          :key="chip.level"
          type="button"
          class="gl-rounded-full gl-border-0 gl-px-3 gl-py-1 gl-text-sm gl-font-bold focus-visible:gl-focus"
          :class="[
            chip.covered
              ? [`severity-bg-${chip.level.toLowerCase()}`, 'gl-text-feedback-strong']
              : ['gl-bg-strong', 'gl-text-subtle'],
            { '!gl-cursor-not-allowed gl-opacity-5': disabled },
          ]"
          :aria-pressed="String(chip.covered)"
          :disabled="disabled"
          data-testid="severity-chip"
          @click="selectSeverity(chip)"
        >
          {{ chip.label }}
        </button>
      </div>
    </gl-form-group>

    <gl-form-group
      v-if="hasRunMode && !isDependency"
      :label="s__('ScanProfiles|Run mode')"
      :description="s__('ScanProfiles|Whether this runs by itself or waits to be asked.')"
    >
      <gl-form-radio-group
        :checked="settings.runMode"
        :disabled="disabled"
        data-testid="run-mode-radios"
        @change="$emit('change', { key: 'runMode', value: $event })"
      >
        <gl-form-radio v-for="option in runModeOptions" :key="option.value" :value="option.value">
          {{ option.text }}
          <template #help>{{ option.description }}</template>
        </gl-form-radio>
      </gl-form-radio-group>
    </gl-form-group>

    <triage-dependency-settings
      v-if="isDependency"
      :settings="settings"
      :errors="errors"
      :disabled="disabled"
      @change="$emit('change', $event)"
    />

    <gl-form-group
      v-if="hasCweClasses"
      :label="s__('ScanProfiles|CWE class targeting')"
      :description="s__('ScanProfiles|Leave empty to include all CWE classes.')"
    >
      <gl-collapsible-listbox
        block
        multiple
        :items="cweItems"
        :selected="selectedCweClasses"
        :toggle-text="cweToggleText"
        :disabled="disabled"
        data-testid="cwe-classes-listbox"
        @select="$emit('change', { key: 'cweClasses', value: $event })"
      />
      <div v-if="selectedCweClasses.length" class="gl-mt-3 gl-flex gl-flex-wrap gl-gap-2">
        <gl-token
          v-for="cwe in selectedCweClasses"
          :key="cwe"
          :view-only="disabled"
          data-testid="cwe-class-token"
          @close="removeCweClass(cwe)"
        >
          {{ cweText(cwe) }}
        </gl-token>
      </div>
    </gl-form-group>

    <gl-form-group
      v-if="hasFalsePositiveAssessment"
      :label="s__('ScanProfiles|False-positive assessment')"
      :description="
        s__('ScanProfiles|Only findings with this false-positive assessment are resolved.')
      "
    >
      <gl-form-radio-group
        :checked="settings.falsePositiveConfidence || ''"
        :disabled="disabled"
        :options="$options.TRIAGE_FALSE_POSITIVE_OPTIONS"
        stacked
        data-testid="false-positive-radios"
        @change="selectFalsePositiveConfidence"
      />
    </gl-form-group>
  </div>
</template>
