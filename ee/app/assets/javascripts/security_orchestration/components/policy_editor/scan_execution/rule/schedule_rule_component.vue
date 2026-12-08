<script>
import {
  GlFormInput,
  GlSprintf,
  GlCollapsibleListbox,
  GlAlert,
  GlTooltipDirective as GlTooltip,
} from '@gitlab/ui';
import { n__, s__, sprintf } from '~/locale';
import { getSelectedOptionsText } from '~/lib/utils/listbox_helpers';
import TimezoneDropdown from '~/vue_shared/components/timezone_dropdown/timezone_dropdown.vue';
import DurationSelector from 'ee/security_orchestration/components/policy_editor/shared/duration_selector/duration_selector.vue';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import { MONTHLY_DAYS_LABEL, SELECT_DAYS_HEADER, getMonthlyDayOptions } from '../../shared/cadence';
import { getHostname, slugify, slugifyToArray } from '../../utils';
import {
  DAYS,
  HOUR_MINUTE_LIST,
  setCronTime,
  parseCronTime,
  getCronPeriod,
  isCronRuleModeSupported,
} from '../lib';
import {
  AGENT_KEY,
  DEFAULT_AGENT_NAME,
  SCAN_EXECUTION_RULE_SCOPE_TYPE,
  SCAN_EXECUTION_RULE_SCOPE_BRANCH_KEY,
  SCAN_EXECUTION_RULE_SCOPE_AGENT_KEY,
  SCAN_EXECUTION_RULE_PERIOD_TYPE,
  SCAN_EXECUTION_RULES_SCHEDULE_KEY,
  SCAN_EXECUTION_RULE_PERIOD_WEEKLY_KEY,
  SCAN_EXECUTION_RULE_PERIOD_MONTHLY_KEY,
} from '../constants';
import { TIME_UNITS } from '../../shared/duration_selector/constants';
import BaseRuleComponent from './base_rule_component.vue';

export default {
  DAYS,
  HOUR_MINUTE_LIST,
  monthlyDayOptions: getMonthlyDayOptions(),
  SCAN_EXECUTION_RULE_PERIOD_TYPE,
  SCAN_EXECUTION_RULE_SCOPE_TYPE,
  SCAN_EXECUTION_RULES_SCHEDULE_KEY,
  TIME_UNITS,
  i18n: {
    monthlyDaysLabel: MONTHLY_DAYS_LABEL,
    monthlyDaysHeader: SELECT_DAYS_HEADER,
  },
  name: 'ScheduleRuleComponent',
  components: {
    BaseRuleComponent,
    DurationSelector,
    GlFormInput,
    GlCollapsibleListbox,
    GlSprintf,
    GlAlert,
    TimezoneDropdown,
  },
  directives: {
    GlTooltip,
  },
  mixins: [glListenersMixin],
  inject: ['timezones'],
  props: {
    initRule: {
      type: Object,
      required: true,
    },
  },
  emits: ['changed'],
  data() {
    const { time, day, dayIndex, timeIndex, daysOfMonth } = parseCronTime(this.initRule.cadence);

    return {
      selectedTime: time,
      selectedDay: day,
      selectedDayIndex: dayIndex,
      selectedTimeIndex: timeIndex,
      selectedDaysOfMonth: daysOfMonth.length ? daysOfMonth : [1],
      cronString: this.initRule.cadence,
      agent: Object.keys(this.initRule.agents || {})[0] || DEFAULT_AGENT_NAME,
      selectedScope:
        AGENT_KEY in this.initRule
          ? SCAN_EXECUTION_RULE_SCOPE_AGENT_KEY
          : SCAN_EXECUTION_RULE_SCOPE_BRANCH_KEY,
      selectedPeriod: getCronPeriod(this.initRule.cadence),
    };
  },
  computed: {
    hostname() {
      return getHostname();
    },
    isBranchScope() {
      return this.selectedScope === SCAN_EXECUTION_RULE_SCOPE_BRANCH_KEY;
    },
    isWeekly() {
      return this.selectedPeriod === SCAN_EXECUTION_RULE_PERIOD_WEEKLY_KEY;
    },
    isUnsupportedCadence() {
      return Boolean(this.initRule.cadence) && !isCronRuleModeSupported(this.initRule.cadence);
    },
    periodMessage() {
      return this.isUnsupportedCadence
        ? s__(
            'ScanExecutionPolicy|on the cron schedule %{cadence} %{timezone}, run for: %{duration}, %{timezoneLabel}',
          )
        : s__(
            'ScanExecutionPolicy|at the following times: %{period} %{days} around %{time} %{timezone}, run for: %{duration}, %{timezoneLabel}',
          );
    },
    isMonthly() {
      return this.selectedPeriod === SCAN_EXECUTION_RULE_PERIOD_MONTHLY_KEY;
    },
    monthlyDaysToggleText() {
      return getSelectedOptionsText({
        options: this.$options.monthlyDayOptions,
        selected: this.selectedDaysOfMonth,
        placeholder: this.$options.i18n.monthlyDaysHeader,
        maxOptionsShown: 2,
      });
    },
    monthlyDaysMessage() {
      return n__('day of the month', 'days of the month', this.selectedDaysOfMonth.length);
    },
    nameSpacesToAdd() {
      return (this.initRule.agents?.[this.agent]?.namespaces || []).join(',') || '';
    },
    timezone() {
      return this.initRule.timezone || '';
    },
    selectedScopeText() {
      return SCAN_EXECUTION_RULE_SCOPE_TYPE[this.selectedScope];
    },
    selectedPeriodText() {
      return SCAN_EXECUTION_RULE_PERIOD_TYPE[this.selectedPeriod];
    },
    timezoneHeader() {
      return this.isBranchScope
        ? s__('ScanExecutionPolicy|Select timezone')
        : s__("ScanExecutionPolicy|Kubernetes agent's timezone");
    },
    timezoneLabel() {
      return this.isBranchScope
        ? sprintf(s__('ScanExecutionPolicy|on %{hostname}'), { hostname: this.hostname })
        : s__('ScanExecutionPolicy|on the Kubernetes agent pod');
    },
    timezoneTooltipText() {
      return this.isBranchScope
        ? sprintf(s__("ScanExecutionPolicy|%{hostname}'s timezone"), { hostname: this.hostname })
        : s__("ScanExecutionPolicy|Kubernetes agent's timezone");
    },
    showTimeWindowWarning() {
      return !this.initRule.time_window?.value;
    },
  },
  methods: {
    convertToListboxItems(items) {
      return Object.entries(items).map(([value, text]) => ({ value, text }));
    },
    handleTimeWindowUpdate(timeWindow) {
      this.triggerChanged({ time_window: timeWindow });
    },
    handleTimeZoneInput({ identifier }) {
      this.triggerChanged({ timezone: identifier });
    },
    triggerChanged(value) {
      this.$emit('changed', { ...this.initRule, ...value });
    },
    triggerChangedScope(value) {
      this.$emit('changed', { type: this.initRule.type, ...value, cadence: this.initRule.cadence });
    },
    resetScope() {
      this.updateNamespaces('');
      this.agent = Object.keys(this.initRule.agents || {})[0] || DEFAULT_AGENT_NAME;
    },
    resetDays() {
      // String, because the weekday listbox matches its option values strictly.
      this.selectedDayIndex = '0';
      this.selectedDay = DAYS[this.selectedDayIndex];
      this.selectedDaysOfMonth = [1];
    },
    setPeriodSelected(key) {
      this.selectedPeriod = key;
      this.resetDays();
      this.setCronString();
    },
    setTimeSelected(key) {
      this.selectedTime = HOUR_MINUTE_LIST[key];
      this.selectedTimeIndex = key;
      this.setCronString();
    },
    setDaySelected(key) {
      this.selectedDay = DAYS[key];
      this.selectedDayIndex = key;
      this.setCronString();
    },
    handleMonthlyDaysInput(days) {
      // Unchecking the last day would emit [], which setCronTime renders as a
      // daily cadence. Keep the previous selection instead of silently changing
      // the schedule the user built.
      if (!days.length) return;

      this.selectedDaysOfMonth = days;
      this.setCronString();
    },
    setCronString() {
      const time = this.selectedTimeIndex;

      if (this.isMonthly) {
        this.cronString = setCronTime({ time, daysOfMonth: this.selectedDaysOfMonth });
      } else if (this.isWeekly) {
        this.cronString = setCronTime({ time, day: this.selectedDayIndex });
      } else {
        this.cronString = setCronTime({ time });
      }

      this.triggerChanged({ cadence: this.cronString });
    },
    setScopeSelected(key) {
      this.selectedScope = key;
      this.resetScope();
      const payload = this.isBranchScope
        ? { branches: [] }
        : { agents: { [DEFAULT_AGENT_NAME]: { namespaces: [] } } };
      this.triggerChangedScope(payload);
    },
    slugifyNamespaces(values) {
      return slugifyToArray(values, ',');
    },
    updateAgent(values) {
      this.agent = slugify(values, '') || DEFAULT_AGENT_NAME;

      this.triggerChanged({
        agents: {
          [this.agent]: {
            namespaces: this.slugifyNamespaces(this.nameSpacesToAdd) || [],
          },
        },
      });
    },
    updateNamespaces(values) {
      this.triggerChanged({
        agents: {
          [this.agent]: {
            namespaces: this.slugifyNamespaces(values),
          },
        },
      });
    },
  },
};
</script>

<template>
  <div>
    <gl-alert v-if="showTimeWindowWarning" variant="warning" :dismissible="false" class="gl-mb-5">
      {{
        s__(
          'ScanExecutionPolicy|A time window is not set. Setting a time window helps distribute scheduled scans and reduces the load on runner infrastructure. We recommend a time window of at least 6 hours.',
        )
      }}
    </gl-alert>
    <base-rule-component
      :default-selected-rule="$options.SCAN_EXECUTION_RULES_SCHEDULE_KEY"
      :init-rule="initRule"
      :is-branch-scope="isBranchScope"
      v-on="glListeners()"
    >
      <template #scopes>
        <gl-collapsible-listbox
          data-testid="rule-component-scope"
          :items="convertToListboxItems($options.SCAN_EXECUTION_RULE_SCOPE_TYPE)"
          :selected="selectedScope"
          :toggle-text="selectedScopeText"
          @select="setScopeSelected"
        />
      </template>

      <template #agents>
        <gl-form-input
          v-if="!isBranchScope"
          class="gl-max-w-34"
          :value="agent"
          :placeholder="s__('ScanExecutionPolicy|Select agent')"
          data-testid="pipeline-rule-agent"
          @update="updateAgent"
        />
      </template>

      <template #namespaces>
        <template v-if="!isBranchScope">
          <span>{{ s__('ScanExecutionPolicy|in namespaces') }}</span>
        </template>

        <gl-form-input
          v-if="!isBranchScope"
          class="gl-max-w-34"
          :value="nameSpacesToAdd"
          :placeholder="s__('ScanExecutionPolicy|Select namespaces')"
          data-testid="pipeline-rule-namespaces"
          @update="updateNamespaces"
        />
      </template>

      <template #period>
        <span class="gl-flex gl-flex-wrap gl-items-center gl-gap-3">
          <gl-sprintf :message="periodMessage">
            <template #cadence>
              <code data-testid="raw-cadence">{{ initRule.cadence }}</code>
            </template>

            <template #period>
              <gl-collapsible-listbox
                data-testid="rule-component-period"
                :items="convertToListboxItems($options.SCAN_EXECUTION_RULE_PERIOD_TYPE)"
                :toggle-text="selectedPeriodText"
                :selected="selectedPeriod"
                @select="setPeriodSelected"
              />
            </template>

            <template #days>
              <gl-collapsible-listbox
                v-if="isWeekly"
                data-testid="rule-component-day"
                :items="convertToListboxItems($options.DAYS)"
                :selected="selectedDayIndex"
                :toggle-text="selectedDay"
                @select="setDaySelected"
              />
              <span v-else-if="isMonthly" class="gl-inline-flex gl-items-center gl-gap-3">
                <gl-collapsible-listbox
                  multiple
                  data-testid="rule-component-monthly-days"
                  :aria-label="$options.i18n.monthlyDaysLabel"
                  :header-text="$options.i18n.monthlyDaysHeader"
                  :items="$options.monthlyDayOptions"
                  :selected="selectedDaysOfMonth"
                  :toggle-text="monthlyDaysToggleText"
                  @select="handleMonthlyDaysInput"
                />
                {{ monthlyDaysMessage }}
              </span>
            </template>

            <template #time>
              <gl-collapsible-listbox
                data-testid="rule-component-time"
                :items="convertToListboxItems($options.HOUR_MINUTE_LIST)"
                :toggle-text="selectedTime"
                :selected="selectedTimeIndex"
                @select="setTimeSelected"
              />
            </template>

            <template #timezoneLabel>
              <span data-testid="timezone-label">{{ timezoneLabel }}</span>
            </template>

            <template #timezone>
              <timezone-dropdown
                v-gl-tooltip.right
                class="gl-max-w-26"
                :header-text="timezoneHeader"
                :value="timezone"
                :timezone-data="timezones"
                :title="timezoneTooltipText"
                @input="handleTimeZoneInput"
              />
            </template>
            <template #duration>
              <duration-selector
                :minimum-seconds="$options.TIME_UNITS.HOUR"
                :time-window="initRule.time_window"
                @changed="handleTimeWindowUpdate"
              />
            </template>
          </gl-sprintf>
        </span>
      </template>
    </base-rule-component>
  </div>
</template>
