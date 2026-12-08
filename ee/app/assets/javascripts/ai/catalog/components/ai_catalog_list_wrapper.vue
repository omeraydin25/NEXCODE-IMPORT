<script>
import FilteredSearchBar from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import {
  filterToQueryObject,
  processFilters,
} from '~/vue_shared/components/filtered_search_bar/filtered_search_utils';
import {
  FILTERED_SEARCH_TERM,
  OPERATOR_OR,
  OPERATORS_IS_OR,
  TOKEN_TITLE_ENABLEMENT,
  TOKEN_TYPE_ENABLEMENT,
} from '~/vue_shared/components/filtered_search_bar/constants';
import { s__ } from '~/locale';
import {
  AI_CATALOG_FILTERED_SEARCH_NAMESPACE,
  AI_CATALOG_FILTERED_SEARCH_TERM_KEY,
  RECENT_SEARCHES_STORAGE_KEY_AI_CATALOG,
  RECENT_SEARCHES_STORAGE_KEY_AI_CATALOG_PROJECT,
  RECENT_SEARCHES_STORAGE_KEY_AI_CATALOG_GROUP,
  SORT_OPTIONS,
} from '../constants';
import AiCatalogEnablementToken from './ai_catalog_enablement_token.vue';
import AiCatalogList from './ai_catalog_list.vue';

export default {
  name: 'AiCatalogListWrapper',
  components: {
    AiCatalogList,
    FilteredSearchBar,
  },
  inject: {
    isGroupNamespace: {},
    isProjectNamespace: {
      default: false,
    },
  },
  props: {
    items: {
      type: Array,
      required: true,
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    pageInfo: {
      type: Object,
      required: true,
    },
    itemTypeConfig: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    emptyStateTitle: {
      type: String,
      required: false,
      default: s__('AICatalog|Get started with the AI Catalog'),
    },
    emptyStateDescription: {
      type: String,
      required: false,
      default: s__(
        'AICatalog|Build agents and flows to automate tasks and solve complex problems.',
      ),
    },
    emptyStateButtonHref: {
      type: String,
      required: false,
      default: null,
    },
    emptyStateButtonText: {
      type: String,
      required: false,
      default: null,
    },
    emptyStateButtonTrackingLabel: {
      type: String,
      required: false,
      default: null,
    },
    emptyStatePrimaryButtonText: {
      type: String,
      required: false,
      default: null,
    },
    emptyStatePrimaryButtonHref: {
      type: String,
      required: false,
      default: null,
    },
    emptyStatePrimaryButtonTrackingLabel: {
      type: String,
      required: false,
      default: null,
    },
    emptyStateTrackingEvent: {
      type: String,
      required: false,
      default: null,
    },
    searchTerm: {
      type: String,
      required: false,
      default: '',
    },
    enabledBy: {
      type: Array,
      required: false,
      default: () => [],
    },
    disabledItemTypeMessages: {
      type: Array,
      required: false,
      default: () => [],
    },
    disableConfirmTitle: {
      type: String,
      required: false,
      default: undefined,
    },
    disableConfirmMessage: {
      type: String,
      required: false,
      default: undefined,
    },
    disableFn: {
      type: Function,
      required: false,
      default: undefined,
    },
    // Full sort string fed to FilteredSearchBar's `initial-sort-by` (e.g. 'STAR_COUNT_DESC').
    // An empty string means the directionless default (CATALOG_PRIORITY), which suppresses
    // the direction toggle via sortDirectionToggleClass.
    initialSortBy: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['filter', 'sort', 'empty-state-click', 'next-page', 'prev-page'],
  data() {
    return {
      // Submitted tokens are kept as-is so the bar restores the operator the user picked.
      enablementTokens: [],
    };
  },
  computed: {
    showSearchAndSort() {
      return (
        this.isLoading ||
        this.items.length > 0 ||
        Boolean(this.searchTerm) ||
        this.enabledBy.length > 0
      );
    },
    sortDirectionToggleClass() {
      // `initialSortBy` is '' when the current sort is directionless (CATALOG_PRIORITY).
      // Callers derive this via `sortingComputeds.initialSortBy`, which maps CATALOG_PRIORITY
      // to '' before passing it to this component, so this prop never receives the literal
      // string 'CATALOG_PRIORITY'.
      //
      // The visual-only suppression (pointer-events + opacity) is a known a11y gap:
      // the button remains focusable and announced as interactive to screen readers.
      // A first-class `disabled` prop on GlSorting is tracked at:
      // https://gitlab.com/gitlab-org/gitlab-services/design.gitlab.com/-/work_items/2712
      return this.initialSortBy === '' ? 'gl-pointer-events-none gl-opacity-50' : '';
    },
    initialFilterValue() {
      return this.searchTerm
        ? [
            ...this.enablementTokens,
            { type: FILTERED_SEARCH_TERM, value: { data: this.searchTerm } },
          ]
        : this.enablementTokens;
    },
    tokens() {
      return this.isGroupNamespace
        ? [
            {
              type: TOKEN_TYPE_ENABLEMENT,
              icon: 'power',
              title: TOKEN_TITLE_ENABLEMENT,
              token: AiCatalogEnablementToken,
              operators: OPERATORS_IS_OR,
              unique: true,
              multiSelect: true,
              options: [
                {
                  icon: 'group',
                  value: 'INHERITANCE',
                  title: s__('AICatalog|Enabled for group'),
                },
                {
                  icon: 'project',
                  value: 'PROJECT_DIRECT',
                  title: s__('AICatalog|Enabled in projects'),
                },
                {
                  icon: 'dash',
                  value: 'NONE',
                  title: s__('AICatalog|Not enabled'),
                },
              ],
            },
          ]
        : this.$options.EMPTY_TOKENS;
    },
    recentSearchesKey() {
      if (this.isGroupNamespace) return RECENT_SEARCHES_STORAGE_KEY_AI_CATALOG_GROUP;
      if (this.isProjectNamespace) return RECENT_SEARCHES_STORAGE_KEY_AI_CATALOG_PROJECT;
      return RECENT_SEARCHES_STORAGE_KEY_AI_CATALOG;
    },
  },
  methods: {
    handleFilter(filters) {
      this.enablementTokens = filters.filter((token) => token?.type === TOKEN_TYPE_ENABLEMENT);
      const query = filterToQueryObject(processFilters(filters), {
        filteredSearchTermKey: AI_CATALOG_FILTERED_SEARCH_TERM_KEY,
        shouldExcludeEmpty: true,
        // No prefix: `=` and `||` both map to the same `enabledBy` list.
        customOperators: [{ operator: OPERATOR_OR, applyOnlyToKey: TOKEN_TYPE_ENABLEMENT }],
      });

      this.$emit('filter', {
        ...query,
        [TOKEN_TYPE_ENABLEMENT]: query[TOKEN_TYPE_ENABLEMENT]?.flat(),
      });
    },
    handleSort(sortValue) {
      this.$emit('sort', sortValue);
    },
  },
  AI_CATALOG_FILTERED_SEARCH_NAMESPACE,
  SORT_OPTIONS,
  EMPTY_TOKENS: [],
};
</script>

<template>
  <div>
    <div v-if="showSearchAndSort" class="gl-border-b gl-bg-subtle gl-p-5">
      <filtered-search-bar
        :namespace="$options.AI_CATALOG_FILTERED_SEARCH_NAMESPACE"
        :tokens="tokens"
        :search-input-placeholder="s__('AICatalog|Search by name or description')"
        :initial-filter-value="initialFilterValue"
        :recent-searches-storage-key="recentSearchesKey"
        :sort-options="$options.SORT_OPTIONS"
        :initial-sort-by="initialSortBy"
        :sort-direction-toggle-class="sortDirectionToggleClass"
        sync-filter-and-sort
        terms-as-tokens
        @on-filter="handleFilter"
        @on-sort="handleSort"
      />
    </div>

    <ai-catalog-list
      :is-loading="isLoading"
      :items="items"
      :item-type-config="itemTypeConfig"
      :page-info="pageInfo"
      :search="searchTerm"
      :has-filters="enabledBy.length > 0"
      :disabled-item-type-messages="disabledItemTypeMessages"
      :disable-confirm-title="disableConfirmTitle"
      :disable-confirm-message="disableConfirmMessage"
      :disable-fn="disableFn"
      :empty-state-title="emptyStateTitle"
      :empty-state-description="emptyStateDescription"
      :empty-state-button-href="emptyStateButtonHref"
      :empty-state-button-text="emptyStateButtonText"
      :empty-state-button-tracking-label="emptyStateButtonTrackingLabel"
      :empty-state-primary-button-text="emptyStatePrimaryButtonText"
      :empty-state-primary-button-href="emptyStatePrimaryButtonHref"
      :empty-state-primary-button-tracking-label="emptyStatePrimaryButtonTrackingLabel"
      :empty-state-tracking-event="emptyStateTrackingEvent"
      @empty-state-click="$emit('empty-state-click')"
      @next-page="$emit('next-page')"
      @prev-page="$emit('prev-page')"
    />
  </div>
</template>
