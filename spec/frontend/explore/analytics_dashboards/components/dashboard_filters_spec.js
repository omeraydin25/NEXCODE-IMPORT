import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import DashboardFilters from '~/explore/analytics_dashboards/components/dashboard_filters.vue';
import FilteredSearchFilter from '~/explore/analytics_dashboards/components/filtered_search_filter.vue';

// Only resolved by the test that does not stub the filter, to simulate a failed chunk load.
jest.mock('ee_component/explore/analytics_dashboards/components/workforce_unit_filter.vue', () => {
  throw new Error('chunk failed');
});

describe('DashboardFilters', () => {
  let wrapper;

  const ScopePickerStub = {
    name: 'ScopePicker',
    props: {
      initialPaths: Array,
      multiSelect: Boolean,
      requirePermissions: Array,
      requireDuoAgentPlatform: Boolean,
      showOrganization: Boolean,
    },
    template: '<div />',
  };
  const DateRangeFilterStub = {
    name: 'DateRangeFilter',
    props: ['defaultOption', 'options', 'dateRangeLimit', 'startDate', 'endDate'],
    template: '<div />',
  };

  const WorkforceUnitFilterStub = {
    name: 'WorkforceUnitFilter',
    props: ['value', 'preloaded'],
    template: '<div />',
  };

  const createComponent = ({
    props = {},
    stubs = { WorkforceUnitFilter: WorkforceUnitFilterStub },
    mountFn = shallowMountExtended,
  } = {}) => {
    wrapper = mountFn(DashboardFilters, {
      propsData: { ...props },
      stubs: {
        ScopePicker: ScopePickerStub,
        DateRangeFilter: DateRangeFilterStub,
        ...stubs,
      },
    });
  };

  const findScopePicker = () => wrapper.findComponent(ScopePickerStub);
  const findWorkforceUnitFilter = () => wrapper.findComponent(WorkforceUnitFilterStub);
  const findDateRangeFilter = () => wrapper.findComponent(DateRangeFilterStub);
  const findFilteredSearch = () => wrapper.findComponent(FilteredSearchFilter);

  describe('workforce unit filter', () => {
    it('is hidden unless the dashboard enables it', () => {
      createComponent();

      expect(findWorkforceUnitFilter().exists()).toBe(false);
    });

    it('is hidden when the dashboard disables it', () => {
      createComponent({ props: { dashboardFilters: { workforceUnit: { enabled: false } } } });

      expect(findWorkforceUnitFilter().exists()).toBe(false);
    });

    describe('when the dashboard enables it', () => {
      const workforceUnits = ['gid://gitlab/Workforce::Unit/1'];

      beforeEach(() => {
        createComponent({
          props: { dashboardFilters: { workforceUnit: { enabled: true } }, workforceUnits },
        });
      });

      it('renders it with the current selection', () => {
        expect(findWorkforceUnitFilter().props('value')).toEqual(workforceUnits);
      });

      it('gives the filter the units a previous load found', () => {
        const workforceUnitsLoaded = { units: [], isComplete: true };
        createComponent({
          props: {
            dashboardFilters: { workforceUnit: { enabled: true } },
            workforceUnitsLoaded,
          },
        });

        expect(findWorkforceUnitFilter().props('preloaded')).toEqual(workforceUnitsLoaded);
      });

      it('forwards a change as set-workforce-units', () => {
        const picked = ['gid://gitlab/Workforce::Unit/2'];
        findWorkforceUnitFilter().vm.$emit('input', picked);

        expect(wrapper.emitted('set-workforce-units')).toEqual([[picked]]);
      });

      it('forwards its availability as workforce-units-ready', () => {
        const units = [{ id: 'gid://gitlab/Workforce::Unit/1' }];
        findWorkforceUnitFilter().vm.$emit('ready', true, units, false);

        expect(wrapper.emitted('workforce-units-ready')).toEqual([
          [true, [{ id: 'gid://gitlab/Workforce::Unit/1' }], false],
        ]);
        expect(wrapper.emitted('ready')).toBeUndefined();
      });

      it('forwards a load failure as workforce-units-error', () => {
        const error = new Error('boom');
        findWorkforceUnitFilter().vm.$emit('error', error);

        expect(wrapper.emitted('workforce-units-error')).toEqual([[error]]);
        expect(wrapper.emitted('error')).toBeUndefined();
      });
    });

    it('reports a failed chunk load as workforce-units-error', async () => {
      createComponent({
        props: { dashboardFilters: { workforceUnit: { enabled: true } } },
        stubs: {},
        mountFn: mountExtended,
      });
      await waitForPromises();

      expect(wrapper.emitted('workforce-units-error')).toEqual([[new Error('chunk failed')]]);
      expect(wrapper.emitted('workforce-units-ready')).toBeUndefined();
    });
  });

  describe('rendering', () => {
    beforeEach(() => createComponent());

    it('renders the filter region wrapper', () => {
      const region = wrapper.findByTestId('dashboard-filters');

      expect(region.exists()).toBe(true);
      expect(region.attributes('role')).toBe('group');
      expect(region.attributes('aria-label')).toBe('Dashboard filters');
    });

    it('renders a single-select scope picker', () => {
      expect(findScopePicker().exists()).toBe(true);
      expect(findScopePicker().props('multiSelect')).toBe(false);
    });

    it('starts the scope picker with no selection when the page passes no scope paths', () => {
      expect(findScopePicker().props('initialPaths')).toEqual([]);
    });

    it('defaults the date range filter to the last 30 days', () => {
      expect(findDateRangeFilter().exists()).toBe(true);
      expect(findDateRangeFilter().props('defaultOption')).toBe('30d');
    });
  });

  describe('dashboard-driven filter config', () => {
    it('applies the YAML defaultOption, options, and numberOfDaysLimit to the date range filter', () => {
      const dashboardFilters = {
        dateRange: {
          enabled: true,
          defaultOption: '365d',
          options: ['7d', '30d', '90d', '180d', '365d', 'custom'],
          numberOfDaysLimit: 365,
        },
      };

      createComponent({ props: { dashboardFilters } });

      expect(findDateRangeFilter().props('defaultOption')).toBe('365d');
      expect(findDateRangeFilter().props('options')).toEqual(dashboardFilters.dateRange.options);
      expect(findDateRangeFilter().props('dateRangeLimit')).toBe(365);
    });

    it('hides the date range filter when the YAML disables it', () => {
      createComponent({
        props: { dashboardFilters: { dateRange: { enabled: false } } },
      });

      expect(findDateRangeFilter().exists()).toBe(false);
    });

    it('hides the scope picker when the YAML disables it', () => {
      createComponent({
        props: { dashboardFilters: { scope: { enabled: false } } },
      });

      expect(findScopePicker().exists()).toBe(false);
    });

    it('emits ready on mount when the YAML disables the scope picker', () => {
      createComponent({
        props: { dashboardFilters: { scope: { enabled: false } } },
      });

      expect(wrapper.emitted('ready')).toEqual([[]]);
    });

    it('leaves ready to the scope picker when it is shown', () => {
      createComponent();

      expect(wrapper.emitted('ready')).toBeUndefined();
    });

    it('makes the scope picker multi-select when the YAML enables multiSelect', () => {
      createComponent({
        props: { dashboardFilters: { scope: { enabled: true, multiSelect: true } } },
      });

      expect(findScopePicker().props('multiSelect')).toBe(true);
    });

    it('hands the YAML requirePermissions to the scope picker', () => {
      createComponent({
        props: { dashboardFilters: { scope: { requirePermissions: ['readProAiAnalytics'] } } },
      });

      expect(findScopePicker().props('requirePermissions')).toEqual(['readProAiAnalytics']);
    });

    it('hands the YAML requireDuoAgentPlatform to the scope picker', () => {
      createComponent({
        props: { dashboardFilters: { scope: { requireDuoAgentPlatform: true } } },
      });

      expect(findScopePicker().props('requireDuoAgentPlatform')).toBe(true);
    });

    it('falls back to the built-in defaults when the YAML omits the filters section', () => {
      createComponent({ props: { dashboardFilters: {} } });

      expect(findDateRangeFilter().props('defaultOption')).toBe('30d');
      expect(findDateRangeFilter().props('options')).toBeUndefined();
      expect(findDateRangeFilter().props('dateRangeLimit')).toBe(0);
      expect(findScopePicker().exists()).toBe(true);
      expect(findScopePicker().props('multiSelect')).toBe(false);
      expect(findScopePicker().props('requirePermissions')).toEqual([]);
      expect(findScopePicker().props('requireDuoAgentPlatform')).toBe(false);
    });
  });

  describe('filtered search', () => {
    const options = [{ token: 'target_branch' }, { token: 'author', operator: 'is' }];
    const searchFilters = { 'target-branch': [{ value: 'main', operator: '=' }] };

    it.each`
      filteredSearch
      ${undefined}
      ${{ options }}
      ${{ enabled: false, options }}
    `('is hidden when the YAML has $filteredSearch', ({ filteredSearch }) => {
      createComponent({ props: { dashboardFilters: { filteredSearch }, hasNamespace: true } });

      expect(findFilteredSearch().exists()).toBe(false);
    });

    it('is hidden until a namespace is selected', () => {
      createComponent({
        props: { dashboardFilters: { filteredSearch: { enabled: true, options } } },
      });

      expect(findFilteredSearch().exists()).toBe(false);
    });

    describe('when the YAML enables it and a namespace is selected', () => {
      beforeEach(() => {
        createComponent({
          props: {
            dashboardFilters: { filteredSearch: { enabled: true, options } },
            searchFilters,
            hasNamespace: true,
          },
        });
      });

      it('renders it with the YAML token options and the tokens the page passes', () => {
        expect(findFilteredSearch().props()).toEqual({
          options,
          initialFilterValue: searchFilters,
          branchesFromMergeRequests: true,
        });
      });

      it('re-emits its change as set-search-filters', () => {
        findFilteredSearch().vm.$emit('change', searchFilters);

        expect(wrapper.emitted('set-search-filters')).toEqual([[searchFilters]]);
      });
    });
  });

  describe('when the page passes a date range, as it does from the URL params', () => {
    const dashboardFilters = { dateRange: { enabled: true, defaultOption: '30d' } };

    it('starts the filter on the option the page resolved, not the configured default', () => {
      createComponent({
        props: { dashboardFilters, dateRangeFilter: { dateRangeOption: '90d' } },
      });

      expect(findDateRangeFilter().props('defaultOption')).toBe('90d');
    });

    it('hands the filter both bounds of a custom range', () => {
      const startDate = new Date('2026-01-05T00:00:00.000Z');
      const endDate = new Date('2026-03-31T00:00:00.000Z');

      createComponent({
        props: {
          dashboardFilters,
          dateRangeFilter: { dateRangeOption: 'custom', startDate, endDate },
        },
      });

      expect(findDateRangeFilter().props()).toMatchObject({
        defaultOption: 'custom',
        startDate,
        endDate,
      });
    });

    it('falls back to the configured default when the page resolved no option', () => {
      createComponent({ props: { dashboardFilters, dateRangeFilter: {} } });

      expect(findDateRangeFilter().props()).toMatchObject({
        defaultOption: '30d',
        startDate: null,
        endDate: null,
      });
    });
  });

  describe('when the page passes scope paths, as it does from the URL param', () => {
    const scopePaths = ['gitlab-org', 'gitlab-org/gitlab'];

    beforeEach(() => createComponent({ props: { scopePaths } }));

    // Handed over whole: the picker is what caps the list, so the bar does not trim it here.
    it('hands them to the picker to start selected', () => {
      expect(findScopePicker().props('initialPaths')).toEqual(scopePaths);
    });
  });

  describe('event re-emission', () => {
    beforeEach(() => createComponent());

    it('re-emits the picker change as set-scope', () => {
      const payload = [
        { id: 1, fullPath: 'gitlab-org', type: 'Group' },
        { id: 2, fullPath: 'gitlab-org/gitlab', type: 'Project' },
      ];

      findScopePicker().vm.$emit('change', payload);

      expect(wrapper.emitted('set-scope')).toEqual([[payload]]);
    });

    it('re-emits a picker error, so the page can surface it', () => {
      const error = new Error('oh no');

      findScopePicker().vm.$emit('error', error);

      expect(wrapper.emitted('error')).toEqual([[error]]);
    });

    it('re-emits the scope picker ready event', () => {
      findScopePicker().vm.$emit('ready');

      expect(wrapper.emitted('ready')).toEqual([[]]);
    });

    it('re-emits the scope picker no-qualifying-groups event', () => {
      findScopePicker().vm.$emit('no-qualifying-groups');

      expect(wrapper.emitted('no-qualifying-groups')).toEqual([[]]);
    });

    it('re-emits date-range filter change as set-date-range', () => {
      const payload = {
        dateRangeOption: '30d',
        startDate: new Date('2026-04-11'),
        endDate: new Date('2026-05-11'),
      };

      findDateRangeFilter().vm.$emit('change', payload);

      expect(wrapper.emitted('set-date-range')).toEqual([[payload]]);
    });
  });

  describe('the Organization option', () => {
    it('is not offered by default', () => {
      createComponent();

      expect(findScopePicker().props('showOrganization')).toBe(false);
    });

    it('is offered when the page offers it', () => {
      createComponent({ props: { showOrganization: true } });

      expect(findScopePicker().props('showOrganization')).toBe(true);
    });
  });
});
