<script>
import { GlToastMixin } from '@gitlab/ui';
import { __, s__ } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import {
  AUTO_RETRY_MAX_SECONDS,
  EXECUTION_QUEUE_DASHBOARD,
  PANEL_FITTED_DISPLAY_TYPES,
} from '~/glql/constants';
import { forget } from '~/glql/core/executor';
import GlqlResolver from '~/glql/components/common/resolver.vue';
import ViewSourceModal from '~/glql/components/common/view_source_modal.vue';
import { copyQuerySource } from '~/glql/utils/common';
import { copyGLQLContents } from '~/glql/utils/copy_as_gfm';
import {
  classifyGlqlError,
  GLQL_ERROR_GENERIC,
  GLQL_ERROR_INVALID_QUERY,
  GLQL_ERROR_LIMIT_EXCEEDED,
  GLQL_ERROR_NO_ACCESS,
  GLQL_ERROR_NOT_CONFIGURED,
  GLQL_ERROR_QUERY_PAUSED,
  GLQL_ERROR_RATE_LIMITED,
  GLQL_ERROR_TIMEOUT,
  GLQL_ERROR_UNAVAILABLE,
  retryAfterSeconds,
} from '~/glql/utils/error_classifier';
import PanelState from '~/analytics/shared/components/panel_state.vue';
import {
  PANEL_STATE_ERROR,
  PANEL_STATE_ERROR_NO_RETRY,
  PANEL_STATE_NO_ACCESS,
  PANEL_STATE_NO_DATA,
  PANEL_STATE_NOT_CONFIGURED,
  PANEL_STATE_UNAVAILABLE,
} from '~/analytics/shared/constants';

const STATE_VARIANT_BY_ERROR_CATEGORY = {
  [GLQL_ERROR_NO_ACCESS]: PANEL_STATE_NO_ACCESS,
  [GLQL_ERROR_NOT_CONFIGURED]: PANEL_STATE_NOT_CONFIGURED,
  [GLQL_ERROR_UNAVAILABLE]: PANEL_STATE_UNAVAILABLE,
  [GLQL_ERROR_TIMEOUT]: PANEL_STATE_ERROR,
  [GLQL_ERROR_RATE_LIMITED]: PANEL_STATE_ERROR,
  [GLQL_ERROR_QUERY_PAUSED]: PANEL_STATE_ERROR,
  // Deterministic query errors: a retry re-runs the same query and fails the same way.
  [GLQL_ERROR_INVALID_QUERY]: PANEL_STATE_ERROR_NO_RETRY,
  // The selection is what is wrong, so a retry fails the same way.
  [GLQL_ERROR_LIMIT_EXCEEDED]: PANEL_STATE_ERROR_NO_RETRY,
  [GLQL_ERROR_GENERIC]: PANEL_STATE_ERROR,
};

const limitExceededMessage = (error) =>
  error.graphQLErrors?.find(
    ({ extensions }) => extensions?.code === 'WORKFORCE_UNIT_USER_LIMIT_EXCEEDED',
  )?.message ||
  error.message ||
  '';

export default {
  name: 'GlqlVisualization',
  EXECUTION_QUEUE_DASHBOARD,
  PANEL_STATE_NO_DATA,
  components: {
    GlqlResolver,
    PanelState,
    ViewSourceModal,
  },
  mixins: [GlToastMixin],
  // Only this wrapper provides it, so GLQL in issues and comments keeps its fixed chart height.
  provide: {
    fitChartToPanel: true,
  },
  // Pages that time their load provide this: a panel registers per query, settles on its result.
  inject: {
    glqlPanelLoad: { default: null },
  },
  props: {
    data: {
      type: String,
      required: false,
      default: '',
    },
    namespace: {
      type: String,
      required: false,
      default: '',
    },
    isProject: {
      type: Boolean,
      required: false,
      default: false,
    },
    options: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    filters: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    // The panel's index in the dashboard's reading order, from the panel component. As the
    // request priority it fills a view top to bottom, and a panel's later pages and comparison
    // never wait behind the panels below it.
    loadPriority: {
      type: Number,
      required: false,
      default: 0,
    },
  },
  emits: ['set-actions', 'reload'],
  data() {
    return {
      resolverResult: undefined,
      stateVariant: null,
      stateDescription: '',
      retryCount: 0,
      autoRetried: false,
      modalVisible: false,
      settledResolverKey: null,
    };
  },
  computed: {
    showEmptyState() {
      return this.resolverResult?.data?.nodes?.length === 0;
    },
    // Stat tiles are too small for the centered state block, so they ask for the compact
    // layout up front; any tile still too short for its state shrinks it through the
    // dashboard-panel-body container queries. Only the compiler may read the query text,
    // so the display type is not recovered from it here.
    compactState() {
      return this.resolverResult?.config?.display === 'stat';
    },
    // The panel merges `gl-overflow-y-hidden` onto this root, so filling it clips anything taller
    // than the tile. Only a paged table or a fitted chart fills; a chart scrolls in the resolver.
    fillsPanel() {
      return (
        Boolean(this.resolverResult?.isPaged) ||
        PANEL_FITTED_DISPLAY_TYPES.has(this.resolverResult?.config?.display)
      );
    },
    emptyStateTitle() {
      return this.options.emptyState?.title ?? '';
    },
    emptyStateDescription() {
      return this.options.emptyState?.description ?? '';
    },
    // GlDashboardPanel hides its actions dropdown when a panel has no actions, so opting out
    // means emitting an empty list. Panels opt out entirely, error state included.
    showActions() {
      return this.options.showActions ?? true;
    },
    // Bundled here rather than passed down as separate options: the resolver is shared with
    // GLQL blocks in comments and descriptions, which have no dashboard to configure a trend.
    comparison() {
      const { comparisonQuery, comparisonDateRangeBinding, trendMetric } = this.options;

      // A binding without a query reruns the panel's own query over the previous period.
      const query = comparisonQuery ?? (comparisonDateRangeBinding ? this.data : null);

      if (!query) return null;

      const comparison = { query, metric: trendMetric };

      // The comparison covers another period, so it can't share the main query's date binding.
      if (comparisonDateRangeBinding) {
        comparison.bindings = this.bindingsFor(comparisonDateRangeBinding);
      }

      return comparison;
    },
    breakdown() {
      if (!this.options.breakdownQuery) return null;

      return { query: this.options.breakdownQuery };
    },
    // The resolver does not re-query on prop changes. Remounting it discards the old instance
    // along with its in-flight requests, so a superseded result can never arrive here.
    // `retryCount` is part of the key because a retry re-runs the same query: nothing else
    // in the key changes, so only a remount forces re-execution.
    resolverKey() {
      return `${this.retryCount}|${this.isProject}|${this.namespace}|${this.data}|${JSON.stringify(this.bindings)}`;
    },
    bindings() {
      return this.bindingsFor(this.options.dateRangeBinding);
    },
    // Null, not an empty object, so the resolver falls back to deriving the namespace from the URL.
    scope() {
      if (!this.namespace) return null;

      return this.isProject ? { project: this.namespace } : { group: this.namespace };
    },
  },
  watch: {
    data() {
      this.onQueryChange();
    },
    // Also clears the empty and error states, so the resolver remounts under the new key.
    scope() {
      this.onQueryChange();
    },
    // The filters prop also carries the date range, so bindings can get a new array
    // reference even when the groups/projects haven't changed. Only reset when the
    // content actually changes, matching the resolver's key, or we'd wipe loaded results.
    bindings(newValue, oldValue) {
      if (JSON.stringify(newValue) !== JSON.stringify(oldValue)) this.onQueryChange();
    },
    resolverKey() {
      this.glqlPanelLoad?.register(this.$el);
    },
  },
  mounted() {
    this.glqlPanelLoad?.register(this.$el);
  },
  beforeUnmount() {
    clearTimeout(this.autoRetryTimeout);
  },
  methods: {
    bindingsFor(dateRangeBinding) {
      const {
        groups = [],
        projects = [],
        workforceUnits = [],
        organization = false,
      } = this.filters;

      const scopeBindings = [
        ['group', groups],
        ['project', projects],
        ['workforceUnit', workforceUnits],
      ]
        .filter(([, paths]) => paths.length)
        .map(([field, paths]) => ({
          target: { kind: 'filter', field },
          value: { kind: 'list', values: paths },
        }));
      const filterBindings = this.options.filterBindings ?? [];

      // A blank value scopes to the current organization, and the scope is then no groups or
      // projects: the picker makes them exclusive.
      if (organization) {
        scopeBindings.push({
          target: { kind: 'filter', field: 'organization' },
          value: { kind: 'string', value: '' },
        });
      }

      if (!dateRangeBinding) return [...scopeBindings, ...filterBindings];

      const { field, from, to } = dateRangeBinding;

      return [
        ...scopeBindings,
        ...filterBindings,
        { target: { kind: 'filter', field }, value: { kind: 'range', from, to } },
      ];
    },
    resetState() {
      clearTimeout(this.autoRetryTimeout);
      this.resolverResult = undefined;
      this.stateVariant = null;
      this.stateDescription = '';
    },
    handleResolverChange({ data, config, fields, isPaged, error, pageError, loading }) {
      this.resolverResult = { data, config, fields, isPaged };

      if (this.glqlPanelLoad && !loading && this.settledResolverKey !== this.resolverKey) {
        this.settledResolverKey = this.resolverKey;
        this.glqlPanelLoad.settle(this.$el);
      }

      const failure = error || pageError;
      const category = failure ? classifyGlqlError(failure) : null;
      // Access, availability and query mistakes are expected states; only unexpected failures
      // are errors worth reporting.
      if (category === GLQL_ERROR_GENERIC) Sentry.captureException(failure);

      const actions = [];
      if (error) {
        this.stateVariant = STATE_VARIANT_BY_ERROR_CATEGORY[category];
        this.stateDescription = this.errorDescription(category, error);

        if (category === GLQL_ERROR_RATE_LIMITED) this.scheduleAutoRetry(error);
      } else {
        this.stateVariant = null;
        this.stateDescription = '';
        // Each automatic retry needs a success in between, so it cannot loop. A failed page turn
        // is not a success.
        if (!loading && !pageError) this.autoRetried = false;

        // A failed page turn keeps its rows on screen, so it gets a toast instead of a panel
        // state. The rows and actions stay, and the user can turn the page again.
        if (pageError) {
          this.$toast.show(
            this.errorDescription(category, pageError) ||
              s__("Analytics|The next page couldn't be loaded. Try again."),
          );
        }

        actions.push(
          { text: __('View source'), action: () => this.viewSource() },
          { text: __('Copy source'), action: () => this.copySource() },
        );

        // "Copy contents" is only rendered if there are results to copy.
        if (data?.count) {
          actions.push({ text: __('Copy contents'), action: () => this.copyAsGFM() });
        }
      }

      actions.push({ text: __('Reload'), action: () => this.reload() });
      this.$emit('set-actions', this.showActions ? actions : []);
    },
    // A new query gets its own automatic retry; retry() keeps the flag so it can't loop.
    onQueryChange() {
      this.autoRetried = false;
      this.resetState();
    },
    // The error state's Retry. Nothing in the resolver key changes, so only a key bump re-runs
    // the query, and the cached result has to go first or the new resolver would read it back.
    retry() {
      forget(this.data, EXECUTION_QUEUE_DASHBOARD);
      this.resetState();
      this.retryCount += 1;
    },
    // The panel state's description for a failure. Empty when the variant's own copy fits.
    errorDescription(category, error) {
      switch (category) {
        case GLQL_ERROR_TIMEOUT:
          return s__('Analytics|The query timed out. Select a shorter date range and try again.');
        case GLQL_ERROR_RATE_LIMITED:
          return s__('Analytics|The query was rate limited. Try again later.');
        case GLQL_ERROR_QUERY_PAUSED:
          return s__(
            'Analytics|The query timed out too often and is paused for up to 15 minutes. Select a shorter date range, or try again later.',
          );
        case GLQL_ERROR_LIMIT_EXCEEDED:
          // The backend message names the limit.
          return limitExceededMessage(error);
        case GLQL_ERROR_INVALID_QUERY:
          // The message is the only way a dashboard author can fix their query.
          return error.message || '';
        default:
          return '';
      }
    },
    scheduleAutoRetry(error) {
      const seconds = retryAfterSeconds(error);
      if (this.autoRetried || seconds === null || seconds > AUTO_RETRY_MAX_SECONDS) return;

      this.autoRetried = true;
      this.autoRetryTimeout = setTimeout(this.retry, seconds * 1000);
    },
    // The panel shows a loading state while it re-fetches its data source, which destroys this
    // visualization and mounts a fresh one, so a key bump here would never mount. Dropping the
    // cached result is what makes that fresh one query again.
    reload() {
      forget(this.data, EXECUTION_QUEUE_DASHBOARD);
      this.$emit('reload');
    },
    viewSource() {
      this.modalVisible = true;
    },
    async copySource() {
      try {
        await copyQuerySource(this.data);
        this.$toast.show(__('Source copied to clipboard'));
      } catch {
        this.$toast.show(__('Failed to copy source to clipboard'));
      }
    },
    async copyAsGFM() {
      await copyGLQLContents({ ...this.resolverResult, el: this.$refs.resolver.$el });
    },
  },
};
</script>

<template>
  <div :class="{ 'gl-h-full': fillsPanel }">
    <panel-state
      v-if="stateVariant"
      :variant="stateVariant"
      :compact="compactState"
      :description="stateDescription"
      @retry="retry"
    />

    <panel-state
      v-else-if="showEmptyState"
      :variant="$options.PANEL_STATE_NO_DATA"
      :compact="compactState"
      :title="emptyStateTitle"
      :description="emptyStateDescription"
    />

    <glql-resolver
      v-else
      ref="resolver"
      :key="resolverKey"
      :glql-query="data"
      :comparison="comparison"
      :breakdown="breakdown"
      :scope="scope"
      :queue="$options.EXECUTION_QUEUE_DASHBOARD"
      :priority="loadPriority"
      :bindings="bindings"
      tracking-event-name="render_analytics_dashboard_glql_panel"
      @change="handleResolverChange"
    />

    <view-source-modal
      v-model="modalVisible"
      :query="data"
      :title="s__('AnalyticsDashboards|Panel query')"
    />
  </div>
</template>
