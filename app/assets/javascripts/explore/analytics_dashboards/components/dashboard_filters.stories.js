import { GlButton } from '@gitlab/ui';
import { s__ } from '~/locale';
import { dashboardThemeArgTypes, withDashboardTheme } from '../stories_decorators';
import { resetButtonCategory } from '../utils';
import DashboardFilters from './dashboard_filters.vue';
import {
  DATE_RANGE_OPTION_CUSTOM,
  DATE_RANGE_OPTION_LAST_30_DAYS,
  DEFAULT_DATE_RANGE_OPTIONS,
} from './constants';
import { createScopePickerApollo, defaultScopePickerHandlers } from './scope_picker_mock_data';
import { CHART_STYLER_INJECTION_KEY } from './visualizations/chart_styles';

export default {
  component: DashboardFilters,
  title: 'explore/analytics_dashboards/components/dashboard_filters',
  decorators: [withDashboardTheme('modern')],
  argTypes: {
    ...dashboardThemeArgTypes,
    resetDisabled: {
      control: 'boolean',
      description: 'Static here. The page enables Reset once a filter differs from its default.',
    },
    dateRangeOption: {
      control: 'select',
      options: DEFAULT_DATE_RANGE_OPTIONS,
      description: '`custom` opens the date range picker, which makes the bar wrap.',
    },
  },
};

const CUSTOM_RANGE = { startDate: new Date(2026, 0, 1), endDate: new Date(2026, 1, 1) };

// Reset lives in the page, not in `DashboardFilters`, so it is repeated here.
const Template = (args, { argTypes }) => ({
  components: { DashboardFilters, GlButton },
  inject: {
    styler: { from: CHART_STYLER_INJECTION_KEY },
  },
  apolloProvider: createScopePickerApollo(defaultScopePickerHandlers),
  props: Object.keys(argTypes),
  computed: {
    resetCategory() {
      return resetButtonCategory(this.styler.name);
    },
    dateRangeFilter() {
      return {
        dateRangeOption: this.dateRangeOption,
        ...(this.dateRangeOption === DATE_RANGE_OPTION_CUSTOM ? CUSTOM_RANGE : {}),
      };
    },
  },
  i18n: {
    reset: s__('AnalyticsDashboards|Reset'),
    resetLabel: s__('AnalyticsDashboards|Reset filters'),
  },
  // The height leaves room for a listbox.
  template: `
    <div style="min-height: 500px;">
      <section class="gl-flex gl-flex-row gl-flex-wrap gl-gap-5 gl-pb-3 gl-pt-4">
        <dashboard-filters :key="dateRangeOption" :date-range-filter="dateRangeFilter" />
        <gl-button
          :category="resetCategory"
          icon="retry"
          class="gl-basis-full md:gl-basis-auto md:gl-self-end"
          :aria-label="$options.i18n.resetLabel"
          :disabled="resetDisabled"
        >
          {{ $options.i18n.reset }}
        </gl-button>
      </section>
    </div>`,
});

export const Default = Template.bind({});
Default.args = {
  resetDisabled: false,
  dateRangeOption: DATE_RANGE_OPTION_LAST_30_DAYS,
};
