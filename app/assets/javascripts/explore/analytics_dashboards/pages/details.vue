<script>
import { computed } from 'vue';
import { isEmpty, mapValues } from 'lodash-es';
import {
  GlAlert,
  GlButton,
  GlDashboardLayout,
  GlEmptyState,
  GlExperimentBadge,
  GlLink,
  GlLoadingIcon,
  GlSprintf,
  GlTabs,
  GlTab,
} from '@gitlab/ui';
import { s__ } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';
import {
  getParameterByName,
  isAbsolute,
  isRootRelative,
  joinPaths,
  setUrlParams,
  updateHistory,
} from '~/lib/utils/url_utility';
import { createAlert } from '~/alert';
import AnalyticsDashboardPanel from '~/explore/analytics_dashboards/components/analytics_dashboard_panel.vue';
import {
  TYPENAME_GROUP,
  TYPENAME_ORGANIZATION,
  TYPENAME_PROJECT,
  TYPENAME_WORKFORCE_UNIT,
} from '~/graphql_shared/constants';
import { convertToGraphQLId, getIdFromGraphQLId } from '~/graphql_shared/utils';
import SectionHeader from '~/explore/analytics_dashboards/components/section_header.vue';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import {
  EXPLORE_DASHBOARD_MARK_PANELS_IN_VIEW_LOADED,
  EXPLORE_DASHBOARD_MARK_SCOPE_SET,
  EXPLORE_DASHBOARD_MEASURE_PANELS_IN_VIEW,
} from '~/performance/constants';
import DashboardFilters from 'ee_else_ce/explore/analytics_dashboards/components/dashboard_filters.vue';
import {
  CHART_STYLE_CLASSIC,
  CHART_STYLER_INJECTION_KEY,
  createStyler,
} from '../components/visualizations/chart_styles';
import DashboardLoader from '../components/dashboard_loader.vue';
import {
  DATE_RANGE_OPTION_LAST_30_DAYS,
  SCOPE_FILTER_QUERY_NAME,
  WORKFORCE_UNITS_QUERY_NAME,
} from '../components/constants';
import {
  EVENT_VIEW_DASHBOARD,
  EVENT_VIEW_DASHBOARD_BY_ORGANIZATION,
  trackDashboardEvent,
  trackOrganizationDashboardEvent,
} from '../tracking';
import { LOAD_TIMED_DASHBOARD_SLUGS } from '../constants';
import { dashboardThemeClass, isSystemDashboardSlug, resetButtonCategory } from '../utils';
import {
  dateRangeFilterFromQuery,
  dateRangeFilterToQueryParams,
  dateRangeFilterToUtc,
  dateRangeOptionToFilter,
  getDateRangeOption,
  searchFiltersFromQuery,
  searchFiltersToQueryParams,
} from '../components/utils';
import { markLoadStep, PanelsInViewTimer } from '../load_performance';

const GLQL_VISUALIZATION_TYPE = 'Glql';

// Match GridStack's initial DOM order for panels with missing coordinates.
const UNPOSITIONED_GRID_COORDINATE = 10000;
const compareGridPositions = (a, b) =>
  (a?.yPos ?? UNPOSITIONED_GRID_COORDINATE) - (b?.yPos ?? UNPOSITIONED_GRID_COORDINATE) ||
  (a?.xPos ?? UNPOSITIONED_GRID_COORDINATE) - (b?.xPos ?? UNPOSITIONED_GRID_COORDINATE);

// Worked out once per panel list: a view's panels are the same array on every render.
const titleTagsByPanels = new WeakMap();
const titleTagsFor = (panels) => {
  if (!titleTagsByPanels.has(panels)) {
    let followsSection = false;
    const tags = {};

    panels
      .toSorted((a, b) => compareGridPositions(a.gridAttributes, b.gridAttributes))
      .forEach(({ id, section }) => {
        tags[id] = followsSection ? 'h4' : 'h3';
        if (section) followsSection = true;
      });

    titleTagsByPanels.set(panels, tags);
  }

  return titleTagsByPanels.get(panels);
};

// Numeric IDs only, so anything else a link carries is ignored.
const workforceUnitsFromUrl = () =>
  (getParameterByName(WORKFORCE_UNITS_QUERY_NAME) ?? '')
    .split(',')
    .filter((id) => /^\d+$/.test(id))
    .map((id) => convertToGraphQLId(TYPENAME_WORKFORCE_UNIT, id));

export default {
  name: 'ExploreAnalyticsDashboardDetails',
  components: {
    GlAlert,
    GlButton,
    GlDashboardLayout,
    GlEmptyState,
    GlExperimentBadge,
    GlLink,
    GlLoadingIcon,
    GlSprintf,
    GlTabs,
    GlTab,
    AnalyticsDashboardPanel,
    SectionHeader,
    DashboardFilters,
    DashboardLoader,
  },
  mixins: [glSlotsMixin, glFeatureFlagsMixin()],
  troubleshootingUrl: helpPagePath('user/analytics/analytics_dashboards'),
  // Provided as computed refs — options-API inject captures the value once
  // at setup, so plain values/getters won't propagate filter changes to panels.
  provide() {
    return {
      namespaceFullPath: computed(() => this.selectedNamespaceFullPath),
      namespaceId: computed(() => this.primaryNamespace?.id ?? null),
      isProject: computed(() => this.isProjectScope),

      // TODO: Investigate how to handle this namespace specific check. It was
      //  previously done in the controller and passed as a data attribute, but it
      //  reads the namespace's root ancestor, so it may need to move into the
      //  data sources that require it.
      //  dataSourceClickhouse is not listed here on purpose: it is an
      //  instance-wide setting provided by the page entry point.
      overviewCountsAggregationEnabled: null,

      isLoadTimed: computed(() => this.isLoadTimed),
      [CHART_STYLER_INJECTION_KEY]: computed(() => createStyler(this.theme)),
      glqlPanelLoad: {
        register: (el) => this.panelsTimer?.register(el),
        settle: (el) => this.panelsTimer?.settle(el),
      },
    };
  },
  data() {
    return {
      filters: {},
      filtersReady: false,
      hasNoQualifyingGroups: false,
      selectedNamespaces: [],
      activeViewIndex: 0,
      switchingViews: false,
      viewCount: 0,
      filtersKey: 0,
      dashboardFilterConfig: null,
      dashboardTheme: null,
      alert: null,
      workforceAlert: null,
      // The picker enforces the upper limit, so hand everything over as-is.
      scopePaths: (getParameterByName(SCOPE_FILTER_QUERY_NAME) ?? '').split(',').filter(Boolean),
      workforceUnits: workforceUnitsFromUrl(),
      // Unknown until the picker reports; it may hide itself (no hierarchy or a failed load).
      workforceUnitsAvailable: null,
    };
  },
  computed: {
    isLoadTimed() {
      return LOAD_TIMED_DASHBOARD_SLUGS.includes(this.$route?.params.slug);
    },
    // A dashboard names its theme in its YAML. Until the flag is on, every dashboard is classic.
    theme() {
      return (
        (this.glFeatures.analyticsDashboardThemes && this.dashboardTheme) || CHART_STYLE_CLASSIC
      );
    },
    hasDashboardTheme() {
      return this.theme !== CHART_STYLE_CLASSIC;
    },
    // On `body`, not the page root, because chart tooltips render in popovers attached to `body`.
    themeClass() {
      return dashboardThemeClass(this.theme);
    },
    resetCategory() {
      return resetButtonCategory(this.theme);
    },
    hasNamespace() {
      return this.selectedNamespaces.length > 0;
    },
    primaryNamespace() {
      return this.selectedNamespaces[0] ?? null;
    },
    // The organization is not an active filter, being what a blank scope already means.
    selectedGroupsAndProjects() {
      return this.selectedNamespaces.filter(({ type }) => type !== TYPENAME_ORGANIZATION);
    },
    selectedNamespaceFullPath() {
      return this.primaryNamespace?.fullPath ?? '';
    },
    isProjectScope() {
      return this.primaryNamespace?.type === TYPENAME_PROJECT;
    },
    // The filters are held in local time, the way the picker and the URL work. Panel queries
    // run in whole UTC days, so the range is converted here to be passed to the panels.
    utcFilters() {
      return {
        ...dateRangeFilterToUtc(this.filters),
        ...(this.activeWorkforceUnits.length && { workforceUnits: this.activeWorkforceUnits }),
      };
    },
    workforceUnitFilterEnabled() {
      return this.dashboardFilterConfig?.workforceUnit?.enabled === true;
    },
    // Only a visible picker owns a selection, so a stray URL param never reaches the panels.
    activeWorkforceUnits() {
      return this.workforceUnitFilterEnabled && this.workforceUnitsAvailable
        ? this.workforceUnits
        : [];
    },
    // Panels wait for the answer so they do not query once unfiltered and again filtered.
    isAwaitingWorkforceUnits() {
      return (
        this.workforceUnitFilterEnabled &&
        this.workforceUnits.length > 0 &&
        this.workforceUnitsAvailable === null
      );
    },
    // A selected group, project or token always counts, but the organization is what a blank
    // scope already means. The date range always has a value, so it only counts when it differs
    // from the default the picker was seeded with.
    hasActiveFilters() {
      const { dateRangeOption } = this.filters;
      const { dateRangeOption: defaultDateRangeOption } = this.defaultDateRangeFilter();

      return Boolean(
        this.selectedGroupsAndProjects.length ||
        !isEmpty(this.filters.searchFilters) ||
        this.activeWorkforceUnits.length ||
        (dateRangeOption && dateRangeOption !== defaultDateRangeOption),
      );
    },
  },
  watch: {
    // Ensure that the previous dashboard view is fully unloaded before the next one is built.
    activeViewIndex() {
      this.switchingViews = true;
      this.$nextTick(() => {
        this.switchingViews = false;
      });
      this.cancelPanelsTimer();

      if (this.hasNamespace) this.trackDashboardView();
    },
    themeClass(themeClass, previousThemeClass) {
      if (previousThemeClass) document.body.classList.remove(previousThemeClass);
      if (themeClass) document.body.classList.add(themeClass);
    },
    // The route reuses this page across dashboards, so drop the old theme until the next one loads.
    '$route.params.slug': function resetTheme() {
      this.dashboardTheme = null;
    },
  },
  created() {
    // Not reactive: only the tracking and the load timing read them.
    this.dashboardConfig = null;
    this.panelsTimer = null;

    // Not reactive, since it can hold thousands of units. A remounted unit filter reuses it
    // instead of fetching the whole tree again, and a dashboard loaded in place checks its URL
    // against it.
    this.workforceUnitsLoaded = null;
  },
  // createAlert renders into the global flash container, which outlives this page, so an alert
  // raised here would otherwise follow the user to the next dashboard.
  beforeUnmount() {
    this.alert?.dismiss();
    this.workforceAlert?.dismiss();
    this.cancelPanelsTimer();
    if (this.themeClass) document.body.classList.remove(this.themeClass);
  },
  methods: {
    // Set the active tab from the `view` query param on load. Default to the
    // first view if the query param wasn't included, or has an invalid index.
    onDashboardLoaded({ config }) {
      this.dashboardConfig = config;
      this.dashboardFilterConfig = config.filters;
      this.dashboardTheme = config.theme ?? null;
      this.filters = {
        ...this.initialDateRangeFilter(),
        ...(config.filters?.filteredSearch?.enabled === true && {
          searchFilters: searchFiltersFromQuery(
            window.location.search,
            config.filters.filteredSearch.options,
          ),
        }),
      };

      const viewParam = getParameterByName('view');
      const viewIndex = (config.views ?? []).findIndex((_, index) => `${index}` === viewParam);

      this.activeViewIndex = viewIndex === -1 ? 0 : viewIndex;
      this.viewCount = config.views?.length ?? 0;

      // A dashboard served from the Apollo cache does not remount the unit filter, so no `ready`
      // follows to check the units this URL names.
      this.workforceUnits = workforceUnitsFromUrl();
      if (this.workforceUnitsLoaded) this.dropUnlistedWorkforceUnits(this.workforceUnitsLoaded);
    },
    // Relative URLs get the instance's subpath; absolute ones leave GitLab, so open in a new tab.
    descriptionLinkAttributes({ url }) {
      if (isAbsolute(url)) return { href: url, target: '_blank', showExternalIcon: true };

      return {
        // eslint-disable-next-line @gitlab/no-hardcoded-urls -- dashboard YAML paths omit the relative URL root
        href: isRootRelative(url) ? joinPaths(gon.relative_url_root || '', url) : url,
      };
    },
    footerFor({ footer }) {
      const view = footer?.dashboardViewLink?.view;

      if (!Number.isInteger(view) || view >= this.viewCount) return null;

      return footer;
    },
    // GlTabs only writes the query param from its own click handler, so sync it here.
    selectDashboardView(viewIndex) {
      this.activeViewIndex = viewIndex;
      updateHistory({ url: setUrlParams({ view: viewIndex }), title: document.title });
    },
    hasViews(config) {
      return Boolean(config.views?.length);
    },
    activeDuoPrompts(config) {
      const viewPrompts = this.hasViews(config)
        ? config.views[this.activeViewIndex]?.duoPrompts
        : null;

      return viewPrompts ?? config.duoPrompts ?? [];
    },
    getPanels(config) {
      // Every panel is namespace-scoped, render none until a namespace is specified
      if (!this.hasNamespace || this.isAwaitingWorkforceUnits) return [];

      if (!this.hasViews(config)) return config.panels;

      return config.views[this.activeViewIndex]?.panels || [];
    },
    layoutConfig(config) {
      return { ...config, panels: this.switchingViews ? [] : this.getPanels(config) };
    },
    panelTitleTag(config, { id }) {
      return titleTagsFor(this.getPanels(config))[id];
    },
    panelTestId({ visualization }) {
      return `panel-${(visualization?.slug ?? '').replaceAll('_', '-')}`;
    },
    sectionTestId({ section: { title = '' } }) {
      return `section-${title.toLowerCase().replaceAll(' ', '-')}`;
    },
    setDateRangeFilter({ dateRangeOption, startDate, endDate }) {
      this.filters = {
        ...this.filters,
        dateRangeOption,
        startDate,
        endDate,
      };
      this.syncDateRangeToUrl(this.filters);
      this.cancelPanelsTimer();
    },
    // Written to history rather than through the router, for the same reason as the scope
    // filter below. Replaced, not pushed, so Back leaves the dashboard rather than walking
    // through every range the user tried.
    syncDateRangeToUrl(filter) {
      updateHistory({
        url: setUrlParams(dateRangeFilterToQueryParams(filter)),
        replace: true,
      });
    },
    setSearchFilters(searchFilters) {
      this.filters = { ...this.filters, searchFilters };
      const params = searchFiltersToQueryParams(searchFilters);
      // A link can carry a token without `[]`, which `railsArraySyntax` leaves behind.
      const url = setUrlParams(mapValues(params, () => null));
      updateHistory({
        url: setUrlParams(params, { url, railsArraySyntax: true }),
        replace: true,
      });
      this.cancelPanelsTimer();
    },
    // The picker emits every pick at once; each namespace's type says whether it belongs in the
    // groups list or the projects list, since panels read the two separately.
    setScopeFilter(namespaces) {
      this.selectedNamespaces = namespaces;
      this.filters = {
        ...this.filters,
        groups: this.pathsOfType(TYPENAME_GROUP),
        projects: this.pathsOfType(TYPENAME_PROJECT),
        organization: this.pathsOfType(TYPENAME_ORGANIZATION).length > 0,
      };

      // The organization is the default for a load with no scope, so it is not written to the URL.
      this.scopePaths = namespaces
        .filter(({ type }) => type !== TYPENAME_ORGANIZATION)
        .map(({ fullPath }) => fullPath);
      this.syncScopeToUrl(this.scopePaths);
      this.startPanelsTimer();

      if (this.hasNamespace) this.trackDashboardView();
    },
    setWorkforceUnits(unitIds) {
      this.workforceUnits = unitIds;
      this.syncWorkforceUnitsToUrl(unitIds);
      this.cancelPanelsTimer();
    },
    // IDs the user cannot list (deleted by a sync, or from another hierarchy) would fail every
    // panel, so only the loaded ones are kept. A load cut short by the page cap proves nothing
    // about the IDs it did not reach, so it keeps them all.
    onWorkforceUnitsReady(available, units = [], isComplete = true) {
      const wasAwaiting = this.isAwaitingWorkforceUnits;
      this.workforceUnitsAvailable = available;
      this.workforceUnitsLoaded = { units, isComplete };
      this.dropUnlistedWorkforceUnits(this.workforceUnitsLoaded);
      this.restartPanelsTimerAfterHold(wasAwaiting);
    },
    dropUnlistedWorkforceUnits({ units, isComplete }) {
      if (!isComplete) return;

      const known = new Set(units.map(({ id }) => id));
      const kept = this.workforceUnits.filter((id) => known.has(id));

      if (kept.length !== this.workforceUnits.length) this.setWorkforceUnits(kept);
    },
    // A failed load can be transient, so the selection stays in the URL for the next visit.
    onWorkforceUnitsError(error) {
      const wasAwaiting = this.isAwaitingWorkforceUnits;
      this.workforceUnitsAvailable = false;
      this.workforceAlert?.dismiss();
      this.workforceAlert = createAlert({
        message: s__('AnalyticsDashboards|Failed to load workforce units. Please try again.'),
        error,
        captureError: false,
      });
      this.restartPanelsTimerAfterHold(wasAwaiting);
    },
    // The scope was set while the panels were held back, so the timer found none to wait for.
    restartPanelsTimerAfterHold(wasAwaiting) {
      if (wasAwaiting && !this.isAwaitingWorkforceUnits) this.startPanelsTimer();
    },
    // Numeric IDs keep the URL short; the GID is rebuilt on load.
    syncWorkforceUnitsToUrl(unitIds) {
      updateHistory({
        url: setUrlParams({
          [WORKFORCE_UNITS_QUERY_NAME]:
            unitIds.map((gid) => getIdFromGraphQLId(gid)).join(',') || null,
        }),
        replace: true,
      });
    },
    // System dashboards are routed by slug. Custom dashboards are routed by ID and their view
    // titles are user-written, so neither is sent.
    trackDashboardView() {
      const slug = this.$route?.params.slug ?? '';
      const isCustom = !isSystemDashboardSlug(slug);
      const viewTitle = this.dashboardConfig?.views?.[this.activeViewIndex]?.title ?? '';

      const properties = {
        label: isCustom ? 'custom' : slug,
        property: isCustom ? '' : viewTitle,
      };

      // The picker never selects the organization together with a group or project.
      if (this.filters.organization) {
        trackOrganizationDashboardEvent(EVENT_VIEW_DASHBOARD_BY_ORGANIZATION, properties);
      } else {
        trackDashboardEvent(EVENT_VIEW_DASHBOARD, this.selectedGroupsAndProjects, properties);
      }
    },
    // Measures from the scope being set until the GLQL panels in view have loaded. A view switch
    // or date range change before then re-queries other panels, so that measurement is dropped.
    startPanelsTimer() {
      this.cancelPanelsTimer();
      if (!this.isLoadTimed || !this.hasNamespace || !this.dashboardConfig) return;

      const expectedPanels = this.getPanels(this.dashboardConfig).filter(
        ({ visualization }) => visualization?.type === GLQL_VISUALIZATION_TYPE,
      ).length;
      if (!expectedPanels) return;

      markLoadStep({ mark: EXPLORE_DASHBOARD_MARK_SCOPE_SET });
      this.panelsTimer = new PanelsInViewTimer({
        expectedPanels,
        onDone: () =>
          markLoadStep({
            mark: EXPLORE_DASHBOARD_MARK_PANELS_IN_VIEW_LOADED,
            measure: EXPLORE_DASHBOARD_MEASURE_PANELS_IN_VIEW,
            start: EXPLORE_DASHBOARD_MARK_SCOPE_SET,
          }),
      });
    },
    cancelPanelsTimer() {
      this.panelsTimer?.cancel();
      this.panelsTimer = null;
    },
    pathsOfType(type) {
      return this.selectedNamespaces
        .filter((namespace) => namespace.type === type)
        .map(({ fullPath }) => fullPath);
    },
    // Written to history rather than through the router, because GlTabs pushes the `view` param
    // the same way: routing this would rebuild the URL from a $route that never saw that push,
    // dropping the active view. Replaced, not pushed, so Back leaves the dashboard.
    syncScopeToUrl(fullPaths) {
      updateHistory({
        url: setUrlParams({ [SCOPE_FILTER_QUERY_NAME]: fullPaths.join(',') || null }),
        replace: true,
      });
    },
    // The picker reports to Sentry itself, so this only has to tell the user. Without it a failed
    // query leaves an empty dropdown with nothing to explain why.
    onScopeError(error) {
      // createAlert only detaches the element it replaces, leaving the instance mounted, and
      // the handle it would be dismissed by is about to be overwritten.
      this.alert?.dismiss();
      this.alert = createAlert({
        message: s__('AnalyticsDashboards|Failed to load groups and projects. Please try again.'),
        error,
        captureError: false,
      });
    },
    // The date range picker renders the dashboard's configured default without emitting it,
    // so seed the range to match. Otherwise a panel falls back to its own default window
    // and the first load can show a different range than the picker names.
    defaultDateRangeFilter() {
      const { dateRange = {} } = this.dashboardFilterConfig ?? {};

      // dashboard_filters.vue renders the picker whenever dateRange.enabled is not false, so
      // this must mirror that: `!dateRange.enabled` would render a picker with nothing behind it.
      if (dateRange.enabled === false) return {};

      const option =
        getDateRangeOption(dateRange.defaultOption) ??
        getDateRangeOption(DATE_RANGE_OPTION_LAST_30_DAYS);

      return dateRangeOptionToFilter(option);
    },
    // A reloaded or shared link restores the range it names, so the page and the picker
    // agree with the URL on load. Anything the URL cannot supply falls back to the default.
    initialDateRangeFilter() {
      const { dateRange = {} } = this.dashboardFilterConfig ?? {};

      if (dateRange.enabled === false) return this.defaultDateRangeFilter();

      const fromQuery = dateRangeFilterFromQuery(window.location.search, {
        ...(dateRange.options && { options: dateRange.options }),
        daysLimit: dateRange.numberOfDaysLimit ?? 0,
      });

      return fromQuery ?? this.defaultDateRangeFilter();
    },
    resetFilters() {
      this.filters = this.defaultDateRangeFilter();
      this.selectedNamespaces = [];
      this.cancelPanelsTimer();
      this.scopePaths = [];
      this.syncScopeToUrl([]);
      this.workforceUnits = [];
      this.syncWorkforceUnitsToUrl([]);
      // Cleared rather than set to the default, so the URL only names a range the user chose.
      this.syncDateRangeToUrl({});
      this.setSearchFilters({});
      this.filtersReady = false;
      // The controls own their selection, so remount them to clear it.
      this.filtersKey += 1;
    },
  },
};
</script>
<template>
  <dashboard-loader @loaded="onDashboardLoaded">
    <template #dashboard="{ config, errors = [], cellHeight, minCellHeight, isSystemDashboard }">
      <h1 class="gl-sr-only">{{ s__('Analytics|GitLab Intelligence') }}</h1>
      <gl-alert
        v-if="errors.length"
        data-testid="dashboard-invalid-config-alert"
        class="gl-mb-5"
        variant="danger"
        :dismissible="false"
        :title="s__('Analytics|Invalid dashboard configuration')"
        :primary-button-text="__('Learn more')"
        :primary-button-link="$options.troubleshootingUrl"
      >
        <ul class="gl-m-0">
          <li v-for="message in errors" :key="message">{{ message }}</li>
        </ul>
      </gl-alert>
      <gl-dashboard-layout
        class="explore-analytics-dashboard"
        filters-class="explore-dashboard-filters"
        :config="layoutConfig(config)"
        :cell-height="cellHeight"
        :min-cell-height="minCellHeight"
        :filters="utcFilters"
      >
        <template v-if="isSystemDashboard && config.status" #title>
          <h2 data-testid="title" class="gl-my-0">{{ config.title }}</h2>
          <gl-experiment-badge data-testid="dashboard-status-badge" :type="config.status" />
        </template>

        <template
          v-if="
            config.descriptionLink ||
            glSlots()['description-append'] ||
            (hasDashboardTheme && config.description)
          "
          #description
        >
          <p
            data-testid="description"
            class="gl-mb-0"
            :class="{ 'gl-text-subtle': hasDashboardTheme }"
          >
            {{ config.description }}
            <gl-sprintf
              v-if="config.descriptionLink && glSlots()['description-append']"
              :message="s__('AnalyticsDashboards|%{descriptionLink} and %{appendedLink}')"
            >
              <template #descriptionLink>
                <gl-link
                  v-bind="descriptionLinkAttributes(config.descriptionLink)"
                  data-testid="description-link"
                  >{{ config.descriptionLink.text }}</gl-link
                >
              </template>
              <template v-if="glSlots()['description-append']" #appendedLink>
                <slot name="description-append"></slot>
              </template>
            </gl-sprintf>
            <template v-else>
              <gl-link
                v-if="config.descriptionLink"
                v-bind="descriptionLinkAttributes(config.descriptionLink)"
                data-testid="description-link"
                >{{ config.descriptionLink.text }}</gl-link
              >
              <slot name="description-append"></slot>
            </template>
          </p>
        </template>

        <template v-if="glSlots().actions" #actions>
          <slot name="actions" :is-system-dashboard="isSystemDashboard"></slot>
        </template>

        <template #filters>
          <gl-tabs
            v-if="hasViews(config)"
            v-model="activeViewIndex"
            class="gl-basis-full"
            :class="{ 'explore-dashboard-pill-tabs': hasDashboardTheme }"
            content-class="gl-hidden"
            :nav-class="{
              'gl-inline-flex gl-grow-0 gl-gap-1 gl-rounded-xl gl-border-0 gl-bg-strong gl-p-2':
                hasDashboardTheme,
            }"
            sync-active-tab-with-query-params
            query-param-name="view"
            data-testid="dashboard-views"
          >
            <gl-tab
              v-for="(view, index) in config.views"
              :key="index"
              :title="view.title"
              :title-link-class="{
                'explore-dashboard-pill-tab gl-h-auto gl-rounded-lg gl-border-0 gl-px-4 gl-py-2 gl-font-semibold gl-text-subtle hover:gl-text-default':
                  hasDashboardTheme,
              }"
            />
          </gl-tabs>
          <dashboard-filters
            :key="filtersKey"
            :dashboard-filters="config.filters"
            :scope-paths="scopePaths"
            :workforce-units="workforceUnits"
            :workforce-units-loaded="workforceUnitsLoaded"
            :date-range-filter="filters"
            :search-filters="filters.searchFilters"
            :has-namespace="hasNamespace"
            @set-date-range="setDateRangeFilter"
            @set-scope="setScopeFilter"
            @set-search-filters="setSearchFilters"
            @set-workforce-units="setWorkforceUnits"
            @workforce-units-ready="onWorkforceUnitsReady"
            @workforce-units-error="onWorkforceUnitsError"
            @ready="filtersReady = true"
            @error="onScopeError"
            @no-qualifying-groups="hasNoQualifyingGroups = true"
          />
          <!-- Outside the filter bar so the remount above cannot destroy it mid-click. -->
          <gl-button
            :category="resetCategory"
            icon="retry"
            class="gl-basis-full md:gl-basis-auto md:gl-self-end"
            :aria-label="s__('AnalyticsDashboards|Reset filters')"
            :disabled="!hasActiveFilters"
            data-testid="dashboard-filters-reset"
            @click="resetFilters"
          >
            {{ s__('AnalyticsDashboards|Reset') }}
          </gl-button>
          <slot
            name="filter-actions"
            :filters="utcFilters"
            :panels="getPanels(config)"
            :duo-prompts="activeDuoPrompts(config)"
            :is-system-dashboard="isSystemDashboard"
          ></slot>
        </template>

        <template #panel="{ panel }">
          <section-header
            v-if="panel.section"
            :title="panel.section.title"
            :description="panel.section.description"
            :tooltip="panel.section.tooltip"
            :data-testid="sectionTestId(panel)"
          />
          <!-- The loader gives a panel the schema rejected a visualization that carries its
               errors, so the panel alert shows them. Only a panel with neither stays empty. -->
          <analytics-dashboard-panel
            v-else-if="panel.visualization"
            :title="panel.title"
            :title-tag="panelTitleTag(config, panel)"
            :title-icon="panel.titleIcon || ''"
            :tooltip="panel.tooltip"
            :footer="footerFor(panel)"
            :visualization="panel.visualization"
            :query-overrides="panel.queryOverrides"
            :views="panel.views"
            :load-priority="panel.loadPriority"
            :filters="utcFilters"
            :data-testid="panelTestId(panel)"
            @select-dashboard-view="selectDashboardView"
          />
        </template>

        <template v-if="isAwaitingWorkforceUnits || (filtersReady && !hasNamespace)" #empty-state>
          <gl-loading-icon
            v-if="isAwaitingWorkforceUnits"
            size="lg"
            class="gl-my-8"
            data-testid="workforce-units-loading"
          />
          <gl-empty-state
            v-else-if="hasNoQualifyingGroups"
            :title="s__('AnalyticsDashboards|No groups available')"
            :description="
              s__(
                'AnalyticsDashboards|This dashboard needs a group where GitLab Duo Agent Platform is turned on and you can view AI analytics.',
              )
            "
            illustration-name="empty-dashboard-md"
            data-testid="no-qualifying-groups-empty-state"
          />
          <gl-empty-state
            v-else
            :title="s__('AnalyticsDashboards|Select a group or project')"
            :description="
              s__('AnalyticsDashboards|Choose a group or project above to see this dashboard.')
            "
            illustration-name="empty-dashboard-md"
            data-testid="no-namespace-empty-state"
          />
        </template>
      </gl-dashboard-layout>
    </template>
  </dashboard-loader>
</template>
