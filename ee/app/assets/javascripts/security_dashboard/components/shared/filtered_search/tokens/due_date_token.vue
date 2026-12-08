<script>
import { GlFilteredSearchToken, GlDropdownDivider } from '@gitlab/ui';
import { getSelectedOptionsText } from '~/lib/utils/listbox_helpers';
import {
  nDaysAfter,
  nDaysBefore,
  nMonthsAfter,
  toISODateFormat,
} from '~/lib/utils/datetime_utility';
import { s__, __ } from '~/locale';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import SearchSuggestion from '../components/search_suggestion.vue';

const VALUES = {
  none: 'none',
  any: 'any',
  overdue: 'overdue',
  today: 'today',
  week: 'week',
  twoWeeks: 'two_weeks',
  month: 'month',
  moreThanMonth: 'more_than_month',
};
const VALID_VALUES = Object.values(VALUES);

const dueBetween = (start, end) => ({
  dueDateAfter: toISODateFormat(start),
  dueDateBefore: toISODateFormat(end),
});

// Both bounds are inclusive dates in the user's local timezone.
const VARIABLES_BY_VALUE = {
  [VALUES.none]: () => ({ dueDateWildcard: 'NONE' }),
  [VALUES.any]: () => ({ dueDateWildcard: 'ANY' }),
  [VALUES.overdue]: (today) => ({ dueDateBefore: toISODateFormat(nDaysBefore(today, 1)) }),
  [VALUES.today]: (today) => dueBetween(today, today),
  [VALUES.week]: (today) => dueBetween(today, nDaysAfter(today, 7)),
  [VALUES.twoWeeks]: (today) => dueBetween(today, nDaysAfter(today, 14)),
  [VALUES.month]: (today) => dueBetween(today, nMonthsAfter(today, 1)),
  [VALUES.moreThanMonth]: (today) => ({
    dueDateAfter: toISODateFormat(nDaysAfter(nMonthsAfter(today, 1), 1)),
  }),
};

export default {
  name: 'DueDateToken',
  validValues: VALID_VALUES,
  transformFilters: (filters) => {
    const value = Array.isArray(filters) ? filters[0] : filters;

    return VARIABLES_BY_VALUE[value]?.(new Date()) ?? {};
  },
  transformQueryParams: (params) => {
    return Array.isArray(params) ? params[0] : params;
  },
  parseQueryParams: (params) => {
    const value = Array.isArray(params) ? params[0] : params;
    return VALID_VALUES.includes(value) ? [value] : undefined;
  },
  components: {
    GlFilteredSearchToken,
    GlDropdownDivider,
    SearchSuggestion,
  },
  mixins: [glListenersMixin],
  props: {
    config: {
      type: Object,
      required: true,
    },
    value: {
      type: Object,
      required: true,
    },
    active: {
      type: Boolean,
      required: true,
    },
  },
  data() {
    return {
      selectedValue: this.value.data?.[0] || '',
    };
  },
  computed: {
    tokenValue() {
      return {
        ...this.value,
        // when the token is active (dropdown is open), we set the value to null to prevent an UX issue
        // in which only the last selected item is being displayed.
        // more information: https://gitlab.com/gitlab-org/gitlab-services/design.gitlab.com/-/issues/2467
        data: this.active ? null : this.selectedValue,
      };
    },
    toggleText() {
      return getSelectedOptionsText({
        selected: this.selectedValue ? [this.selectedValue] : [],
        options: [...this.$options.wildcardItems, ...this.$options.rangeItems],
        placeholder: this.config.title ?? s__('SecurityReports|Due date'),
      });
    },
  },
  methods: {
    toggleSelected(val) {
      this.selectedValue = val;
    },
  },
  wildcardItems: [
    { value: VALUES.none, text: __('None') },
    { value: VALUES.any, text: __('Any') },
  ],
  rangeItems: [
    { value: VALUES.overdue, text: s__('SecurityReports|Overdue') },
    { value: VALUES.today, text: s__('SecurityReports|Due today') },
    { value: VALUES.week, text: s__('SecurityReports|Due within a week') },
    { value: VALUES.twoWeeks, text: s__('SecurityReports|Due within 2 weeks') },
    { value: VALUES.month, text: s__('SecurityReports|Due within a month') },
    { value: VALUES.moreThanMonth, text: s__('SecurityReports|Due in more than a month') },
  ],
};
</script>

<template>
  <gl-filtered-search-token
    :config="config"
    v-bind="{ ...$props, ...$attrs }"
    :value="tokenValue"
    v-on="glListeners()"
    @select="toggleSelected"
  >
    <template #view>
      <span data-testid="due-date-token-placeholder">{{ toggleText }}</span>
    </template>
    <template #suggestions>
      <search-suggestion
        v-for="item in $options.wildcardItems"
        :key="item.value"
        :value="item.value"
        :text="item.text"
        :selected="item.value === selectedValue"
        :data-testid="`due-date-suggestion-${item.value}`"
      />
      <gl-dropdown-divider />
      <search-suggestion
        v-for="item in $options.rangeItems"
        :key="item.value"
        :value="item.value"
        :text="item.text"
        :selected="item.value === selectedValue"
        :data-testid="`due-date-suggestion-${item.value}`"
      />
    </template>
  </gl-filtered-search-token>
</template>
