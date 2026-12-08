<script>
import { defineAsyncComponent } from 'vue';
import { GlButton, GlKeysetPagination, GlSkeletonLoader, GlToastMixin } from '@gitlab/ui';
import { isEmpty } from 'lodash-es';
import IssuableBulkEditSidebar from '~/vue_shared/issuable/list/components/issuable_bulk_edit_sidebar.vue';
import { evictNamespaceWorkItems } from '~/work_items/list/graphql/cache_updates';
import getWorkItemsRestQuery from 'ee_else_ce/work_items/list/graphql/get_work_items_rest.query.graphql';
import { CREATED_DESC } from '~/work_items/list/constants';
import { scrollUp } from '~/lib/utils/scroll_utils';
import { s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { DEFAULT_PAGE_SIZE, DEFAULT_SKELETON_COUNT } from '~/vue_shared/issuable/list/constants';
import { getParameterByName, removeParams, updateHistory } from '~/lib/utils/url_utility';
import { DETAIL_VIEW_QUERY_PARAM_NAME } from '../constants';
import { orderByIds, reorderIds } from '../utils/ordering';
import { findDetailPanelWorkItem, getSortedWorkItems, getWorkItemsConnection } from '../utils';
import { COLUMN_DIRECTION, TABLE_COLUMNS } from './constants';
import WorkItemTableColumnActions from './components/work_item_table_column_actions.vue';
import WorkItemTableRow from './components/work_item_table_row.vue';

export default {
  name: 'TableView',
  COLUMN_DIRECTION,
  components: {
    GlButton,
    GlKeysetPagination,
    GlSkeletonLoader,
    IssuableBulkEditSidebar,
    WorkItemTableColumnActions,
    WorkItemTableRow,
    WorkItemBulkEditSidebar: defineAsyncComponent(
      () => import('~/work_items/list/components/work_item_bulk_edit_sidebar.vue'),
    ),
  },
  mixins: [GlToastMixin],
  inject: [
    'hasIssuableHealthStatusFeature',
    'hasIssueWeightsFeature',
    'hasIterationsFeature',
    'hasStatusFeature',
    'isGroup',
    'workItemType',
  ],
  provide() {
    return {
      rootPageFullPath: this.rootPageFullPath,
    };
  },
  // The list and table views share a prop contract, and the table doesn't use every list-only
  // prop, so keep the rest from landing on the root element.
  inheritAttrs: false,
  apollo: {
    restWorkItems() {
      return this.createWorkItemQuery(getWorkItemsRestQuery);
    },
  },
  props: {
    rootPageFullPath: {
      type: String,
      required: true,
    },
    queryVariables: {
      type: Object,
      required: true,
    },
    skipQuery: {
      type: Boolean,
      required: false,
      default: false,
    },
    error: {
      type: String,
      required: false,
      default: undefined,
    },
    displaySettings: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    pageSize: {
      type: Number,
      required: false,
      default: DEFAULT_PAGE_SIZE,
    },
    isViewModeKnown: {
      type: Boolean,
      required: false,
      default: true,
    },
    isSortKeyInitialized: {
      type: Boolean,
      required: true,
    },
    workItemsCount: {
      type: Number,
      required: false,
      default: 0,
    },
    activeItem: {
      type: Object,
      required: false,
      default: null,
    },
    showBulkEditSidebar: {
      type: Boolean,
      required: false,
      default: false,
    },
    checkedIssuableIds: {
      type: Array,
      required: false,
      default: () => [],
    },
    canManageColumns: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: [
    'namespace-data-loaded',
    'page-info',
    'refetch-data',
    'set-active-item',
    'set-checked-issuable-ids',
    'set-error',
    'set-page-params',
    'toggle-bulk-edit-sidebar',
    'update-table-settings',
    'work-items-changed',
  ],
  data() {
    return {
      restWorkItems: [],
      isInitialLoadComplete: false,
      bulkEditInProgress: false,
      namespaceId: null,
      pageInfo: {},
      announcement: '',
    };
  },
  computed: {
    workItems() {
      return getSortedWorkItems(this.restWorkItems, this.queryVariables.sort || CREATED_DESC);
    },
    // Includes hidden columns, so a move can slot the new order around them and they keep
    // their spot when shown again.
    orderedColumns() {
      const licensed = TABLE_COLUMNS.filter((column) => this.isColumnLicensed(column));
      const movable = orderByIds({
        order: this.displaySettings?.namespacePreferences?.tableColumnOrder,
        values: licensed.filter((column) => !column.fixed),
        getId: (column) => column.key,
      });
      return [...licensed.filter((column) => column.fixed), ...movable];
    },
    columns() {
      return this.orderedColumns.filter((column) => !this.isColumnHidden(column));
    },
    movableColumns() {
      return this.columns.filter((column) => !column.fixed);
    },
    hiddenMetadataKeys() {
      return this.displaySettings?.namespacePreferences?.hiddenMetadataKeys || [];
    },
    workItemDetailPanelEnabled() {
      return this.displaySettings?.commonPreferences?.shouldOpenItemsInSidePanel ?? true;
    },
    checkedIssuables() {
      return this.workItems.filter((workItem) => this.checkedIssuableIds.includes(workItem.id));
    },
    isLoading() {
      return this.$apollo.queries.restWorkItems.loading;
    },
    showPaginationControls() {
      return !this.isLoading && (this.pageInfo.hasNextPage || this.pageInfo.hasPreviousPage);
    },
    shouldLoad() {
      return !this.isInitialLoadComplete || (!this.isSortKeyInitialized && !this.error);
    },
    showSkeleton() {
      return this.isLoading || this.shouldLoad;
    },
    skeletonRowCount() {
      const { workItemsCount, pageSize } = this;
      if (!workItemsCount) {
        return DEFAULT_SKELETON_COUNT;
      }
      return Math.min(workItemsCount, pageSize);
    },
    showListEmptyState() {
      return !this.showSkeleton && !this.error && this.workItems.length === 0;
    },
  },
  watch: {
    workItems: {
      handler(value) {
        if (!this.shouldLoad && !this.isLoading) {
          this.checkDetailPanelParams();
        }
        this.$emit('work-items-changed', {
          count: value.length,
          ids: value.map((workItem) => workItem.id),
        });
      },
      immediate: true,
    },
    $route(newValue) {
      if (newValue.query[DETAIL_VIEW_QUERY_PARAM_NAME]) {
        this.checkDetailPanelParams();
      } else {
        this.$emit('set-active-item', null);
      }
    },
  },
  methods: {
    createWorkItemQuery(query) {
      return {
        query,
        context: {
          featureCategory: 'portfolio_management',
        },
        variables() {
          return this.queryVariables;
        },
        update(data) {
          return getWorkItemsConnection(data, true)?.nodes ?? [];
        },
        skip() {
          return isEmpty(this.queryVariables) || this.skipQuery;
        },
        result({ data }) {
          this.handleTableDataResults(data);
        },
        error(error) {
          this.$emit(
            'set-error',
            s__('WorkItem|Something went wrong when fetching work items. Please try again.'),
          );
          Sentry.captureException(error);
        },
      };
    },
    handleTableDataResults(data) {
      this.pageInfo = getWorkItemsConnection(data, true)?.pageInfo ?? {};
      this.$emit('page-info', this.pageInfo);
      this.namespaceId = data?.namespace?.id;

      if (data?.namespace) {
        this.namespaceId = data.namespace.id;
        this.$emit('namespace-data-loaded', { namespaceName: data.namespace.name, data });
      }
      this.isInitialLoadComplete = true;
    },
    checkDetailPanelParams() {
      const queryParam = getParameterByName(DETAIL_VIEW_QUERY_PARAM_NAME);

      if (!queryParam) {
        this.$emit('set-active-item', null);
        return;
      }

      const { item, notFound } = findDetailPanelWorkItem(
        queryParam,
        this.workItems,
        this.activeItem,
      );
      if (item) {
        this.$emit('set-active-item', item);
      } else if (notFound) {
        updateHistory({ url: removeParams([DETAIL_VIEW_QUERY_PARAM_NAME]) });
      }
    },
    handleSetActiveItem(item) {
      this.$emit('set-active-item', item);
      if (!item) {
        updateHistory({ url: removeParams([DETAIL_VIEW_QUERY_PARAM_NAME]) });
      }
    },
    isIssuableChecked(workItem) {
      return this.checkedIssuableIds.includes(workItem.id);
    },
    updateCheckedIssuableIds(workItem, toCheck) {
      const isIdChecked = this.isIssuableChecked(workItem);
      if (toCheck && !isIdChecked) {
        this.$emit('set-checked-issuable-ids', [...this.checkedIssuableIds, workItem.id]);
      }
      if (!toCheck && isIdChecked) {
        this.$emit(
          'set-checked-issuable-ids',
          this.checkedIssuableIds.filter((id) => id !== workItem.id),
        );
      }
    },
    handleBulkEditSuccess(event) {
      this.$emit('toggle-bulk-edit-sidebar', false);
      this.refetchItems(event);
      if (event?.toastMessage) {
        this.$toast.show(event.toastMessage);
      }
    },
    refetchItems({ refetchCounts = false } = {}) {
      if (refetchCounts) {
        this.$emit('refetch-data', 'counts');
      }
      evictNamespaceWorkItems(this.$apollo.provider.defaultClient.cache, this.namespaceId, {
        useRestApi: true,
      });
    },
    handleNextPage() {
      this.$emit('set-page-params', {
        afterCursor: this.pageInfo.endCursor,
        firstPageSize: this.pageSize,
      });
      scrollUp();
    },
    handlePreviousPage() {
      this.$emit('set-page-params', {
        beforeCursor: this.pageInfo.startCursor,
        lastPageSize: this.pageSize,
      });
      scrollUp();
    },
    isColumnLicensed(column) {
      return !column.licensedFeature || Boolean(this[column.licensedFeature]);
    },
    isColumnHidden(column) {
      return Boolean(column.metadataKey) && this.hiddenMetadataKeys.includes(column.metadataKey);
    },
    movableIndex(column) {
      return this.movableColumns.findIndex(({ key }) => key === column.key);
    },
    canMoveColumn(column, direction) {
      const target = this.movableIndex(column) + direction;
      return !column.fixed && target >= 0 && target < this.movableColumns.length;
    },
    async onColumnMove(column, direction) {
      if (!this.canMoveColumn(column, direction)) {
        return;
      }

      const visibleKeys = this.movableColumns.map(({ key }) => key);
      const index = this.movableIndex(column);
      visibleKeys.splice(index, 1);
      visibleKeys.splice(index + direction, 0, column.key);

      this.$emit('update-table-settings', {
        tableColumnOrder: reorderIds({
          visibleIds: visibleKeys,
          currentOrder: this.orderedColumns.filter(({ fixed }) => !fixed).map(({ key }) => key),
        }),
      });

      const message =
        direction === COLUMN_DIRECTION.LEFT
          ? s__('WorkItem|Moved %{field} left')
          : s__('WorkItem|Moved %{field} right');
      this.notify(sprintf(message, { field: column.label }, false));
      await this.$nextTick();
      this.focusColumnActions(column.key);
    },
    async onColumnHide(column) {
      // Columns can share a metadataKey (Start date and Due date), so they hide together.
      const position = this.movableIndex(column);
      const remaining = this.movableColumns.filter(
        ({ metadataKey }) => metadataKey !== column.metadataKey,
      );
      const neighbour =
        remaining.find((other) => this.movableIndex(other) > position) ?? remaining.at(-1);

      this.$emit('update-table-settings', {
        hiddenMetadataKeys: [...this.hiddenMetadataKeys, column.metadataKey],
      });

      this.notify(sprintf(s__('WorkItem|%{field} hidden'), { field: column.label }, false));
      await this.$nextTick();
      if (neighbour) {
        this.focusColumnActions(neighbour.key);
      }
    },
    focusColumnActions(key) {
      this.$el
        .querySelector(`[data-column-key="${key}"] [data-testid="table-column-actions"] button`)
        ?.focus();
    },
    async notify(message) {
      this.$toast.show(message);
      this.announcement = '';
      await this.$nextTick();
      this.announcement = message;
    },
  },
};
</script>

<template>
  <div v-if="!isViewModeKnown && !error" role="status">
    <span class="gl-sr-only">{{ __('Loading') }}</span>
  </div>

  <div v-else class="issuable-list-container" data-testid="table-view">
    <div class="gl-sr-only" aria-live="polite" data-testid="table-announcement">
      {{ announcement }}
    </div>
    <issuable-bulk-edit-sidebar :expanded="showBulkEditSidebar">
      <template #bulk-edit-actions>
        <gl-button
          :disabled="!checkedIssuables.length || bulkEditInProgress"
          form="work-item-list-bulk-edit"
          :loading="bulkEditInProgress"
          type="submit"
          variant="confirm"
        >
          {{ __('Update selected') }}
        </gl-button>
        <gl-button class="gl-float-right" @click="$emit('toggle-bulk-edit-sidebar', false)">
          {{ __('Cancel') }}
        </gl-button>
      </template>
      <template #sidebar-items>
        <div class="work-item-bulk-edit-sidebar-wrapper gl-overflow-y-auto">
          <work-item-bulk-edit-sidebar
            v-if="showBulkEditSidebar"
            :checked-items="checkedIssuables"
            :full-path="rootPageFullPath"
            :is-group="isGroup"
            @finish="bulkEditInProgress = false"
            @start="bulkEditInProgress = true"
            @success="handleBulkEditSuccess"
          />
        </div>
      </template>
    </issuable-bulk-edit-sidebar>

    <div
      v-if="workItems.length > 0 || showSkeleton"
      class="gl-border gl-overflow-x-auto gl-rounded-lg"
    >
      <table
        class="gl-min-w-full gl-table-fixed gl-border-collapse gl-text-sm"
        data-testid="work-item-table"
      >
        <caption class="gl-sr-only">
          {{
            __('Work items')
          }}
        </caption>
        <colgroup>
          <col v-if="showBulkEditSidebar" class="gl-w-10" />
          <col v-for="column in columns" :key="column.key" :class="column.widthClass" />
        </colgroup>
        <thead>
          <tr class="gl-border-b gl-bg-subtle">
            <!-- Select all lives in the filtered search bar, so this only names the column. -->
            <th v-if="showBulkEditSidebar" scope="col" class="gl-border-r gl-px-4 gl-py-3">
              <span class="gl-sr-only">{{ s__('WorkItem|Select work item') }}</span>
            </th>
            <th
              v-for="column in columns"
              :key="column.key"
              scope="col"
              :data-column-key="column.key"
              class="gl-group gl-border-r gl-py-3 gl-pl-4 last:gl-border-r-0"
              :class="canManageColumns && !column.fixed ? 'gl-pr-3' : 'gl-pr-4'"
            >
              <div class="gl-flex gl-items-center gl-gap-2">
                <span class="gl-min-w-0 gl-grow gl-truncate">{{ column.label }}</span>
                <work-item-table-column-actions
                  v-if="canManageColumns && !column.fixed && isSortKeyInitialized"
                  class="-gl-my-2 gl-shrink-0 gl-opacity-0 gl-transition-opacity focus-within:gl-opacity-10 group-hover:gl-opacity-10"
                  :column-label="column.label"
                  :can-move-left="canMoveColumn(column, $options.COLUMN_DIRECTION.LEFT)"
                  :can-move-right="canMoveColumn(column, $options.COLUMN_DIRECTION.RIGHT)"
                  :can-hide="Boolean(column.metadataKey)"
                  @move-column="onColumnMove(column, $event)"
                  @hide-column="onColumnHide(column)"
                />
              </div>
            </th>
          </tr>
        </thead>
        <tbody v-if="showSkeleton" aria-busy="true">
          <tr v-for="row in skeletonRowCount" :key="`skeleton-${row}`" class="gl-border-b">
            <td v-if="showBulkEditSidebar" class="gl-border-r gl-px-4 gl-py-3"></td>
            <td
              v-for="column in columns"
              :key="column.key"
              class="gl-border-r gl-px-4 gl-py-3 last:gl-border-r-0"
            >
              <gl-skeleton-loader :width="60" :lines="1" equal-width-lines />
            </td>
          </tr>
        </tbody>
        <tbody v-else>
          <work-item-table-row
            v-for="workItem in workItems"
            :key="workItem.id"
            :item="workItem"
            :columns="columns"
            :active-item="activeItem"
            :detail-panel-enabled="workItemDetailPanelEnabled"
            :show-checkbox="showBulkEditSidebar"
            :checked="isIssuableChecked(workItem)"
            @set-active-item="handleSetActiveItem"
            @checked-input="updateCheckedIssuableIds(workItem, $event)"
          />
        </tbody>
      </table>
    </div>

    <div v-if="showPaginationControls" class="gl-mt-6 gl-flex gl-justify-center">
      <gl-keyset-pagination
        :has-next-page="pageInfo.hasNextPage"
        :has-previous-page="pageInfo.hasPreviousPage"
        @next="handleNextPage"
        @prev="handlePreviousPage"
      />
    </div>

    <slot v-if="showListEmptyState" name="list-empty-state"></slot>
  </div>
</template>
