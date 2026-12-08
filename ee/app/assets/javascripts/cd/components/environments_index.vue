<script>
import { GlButton, GlButtonGroup, GlEmptyState, GlLoadingIcon, GlSprintf } from '@gitlab/ui';
import { produce } from 'immer';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import {
  ENVIRONMENT_FILTERS,
  ENVIRONMENTS_PAGE_SIZE,
  STATUS_ALL,
  VIEW_GRID,
  VIEW_LIST,
  VIEW_MODE_KEY,
} from '../constants';
import cdEnvironmentsQuery from '../graphql/environments/cd_environments.query.graphql';
import EnvironmentList from './environment_list.vue';
import NewEnvironmentPanel from './new_environment_panel.vue';
import FilterBar from './shared/filter_bar.vue';

export default {
  name: 'EnvironmentsIndex',
  components: {
    GlButton,
    GlButtonGroup,
    GlEmptyState,
    GlLoadingIcon,
    EnvironmentList,
    NewEnvironmentPanel,
    PageHeading,
    FilterBar,
    GlSprintf,
  },
  data() {
    return {
      environmentsConnection: null,
      totalEnvironmentsCount: 0,
      selectedFilterId: STATUS_ALL,
      searchTerm: '',
      isPanelOpen: false,
      isInitialLoad: true,
      isLoadingMore: false,
      viewMode: localStorage.getItem(VIEW_MODE_KEY) ?? VIEW_GRID,
    };
  },
  apollo: {
    environmentsConnection: {
      query: cdEnvironmentsQuery,
      variables() {
        return this.queryVariables;
      },
      update(data) {
        return data?.organization?.cdEnvironments ?? null;
      },
      result({ data }) {
        if (this.isInitialLoad) {
          this.totalEnvironmentsCount = data?.organization?.cdEnvironments?.count ?? 0;
        }
        this.isInitialLoad = false;
      },
      error(error) {
        this.isInitialLoad = false;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isGridView() {
      return this.viewMode === VIEW_GRID;
    },
    statusFilters() {
      return Object.entries(ENVIRONMENT_FILTERS).map(([id, text]) => ({ id, text }));
    },
    tierFilter() {
      return this.selectedFilterId === STATUS_ALL ? null : this.selectedFilterId;
    },
    queryVariables() {
      return {
        search: this.searchTerm.trim(),
        tier: this.tierFilter,
        first: ENVIRONMENTS_PAGE_SIZE,
      };
    },
    environments() {
      return this.environmentsConnection?.nodes || [];
    },
    pageInfo() {
      return this.environmentsConnection?.pageInfo || {};
    },
    hasNextPage() {
      return Boolean(this.pageInfo.hasNextPage);
    },
    isLoading() {
      return this.$apollo.queries.environmentsConnection.loading;
    },
    isPageLoading() {
      return this.isInitialLoad;
    },
    isListLoading() {
      return !this.isInitialLoad && this.isLoading && !this.isLoadingMore;
    },
    hasFilters() {
      return Boolean(this.searchTerm.trim()) || this.selectedFilterId !== STATUS_ALL;
    },
    showFilterEmptyState() {
      return !this.isListLoading && this.hasFilters && !this.environments.length;
    },
    environmentsCount() {
      return this.environmentsConnection?.count ?? 0;
    },
  },
  methods: {
    onFilterSelected(id) {
      this.selectedFilterId = id;
    },
    onSearch(term) {
      this.searchTerm = term;
    },
    clearFilters() {
      this.selectedFilterId = STATUS_ALL;
      this.searchTerm = '';
    },
    async loadMore() {
      if (this.isLoadingMore || !this.hasNextPage) {
        return;
      }

      this.isLoadingMore = true;

      try {
        await this.$apollo.queries.environmentsConnection.fetchMore({
          variables: { ...this.queryVariables, after: this.pageInfo.endCursor },
          updateQuery(previousResult, { fetchMoreResult }) {
            const previousNodes = previousResult.organization.cdEnvironments.nodes;

            return produce(fetchMoreResult, (draftState) => {
              draftState.organization.cdEnvironments.nodes = [
                ...previousNodes,
                ...fetchMoreResult.organization.cdEnvironments.nodes,
              ];
            });
          },
        });
      } catch (error) {
        Sentry.captureException(error);
      } finally {
        this.isLoadingMore = false;
      }
    },
    openPanel() {
      this.isPanelOpen = true;
    },
    closePanel() {
      this.isPanelOpen = false;
    },
    setGridView() {
      this.viewMode = VIEW_GRID;
      localStorage.setItem(VIEW_MODE_KEY, VIEW_GRID);
    },
    setListView() {
      this.viewMode = VIEW_LIST;
      localStorage.setItem(VIEW_MODE_KEY, VIEW_LIST);
    },
  },
};
</script>

<template>
  <div>
    <page-heading :heading="s__('ContinuousDeployment|Environments')">
      <template #actions>
        <gl-button-group>
          <gl-button
            icon="applications"
            :selected="isGridView"
            :aria-label="s__('ContinuousDeployment|Grid view')"
            data-testid="grid-view-button"
            @click="setGridView"
          />
          <gl-button
            icon="list-bulleted"
            :selected="!isGridView"
            :aria-label="s__('ContinuousDeployment|List view')"
            data-testid="list-view-button"
            @click="setListView"
          />
        </gl-button-group>
        <gl-button variant="confirm" data-testid="register-environment-button" @click="openPanel">
          {{ s__('ContinuousDeployment|Register environment') }}
        </gl-button>
      </template>
      <template #description>
        <gl-sprintf
          :message="
            s__(
              'ContinuousDeployment|%{environmentsCount} of %{totalEnvironmentsCount} environments',
            )
          "
        >
          <template #environmentsCount>
            {{ environmentsCount }}
          </template>
          <template #totalEnvironmentsCount>
            {{ totalEnvironmentsCount }}
          </template>
        </gl-sprintf>
      </template>
    </page-heading>
    <filter-bar
      :filters="statusFilters"
      :selected-filter-id="selectedFilterId"
      :search-term="searchTerm"
      :search-placeholder="s__('ContinuousDeployment|Filter environments...')"
      @filter-selected="onFilterSelected"
      @search="onSearch"
    />
    <gl-loading-icon v-if="isPageLoading" size="lg" class="gl-mt-5" data-testid="page-loader" />
    <gl-empty-state
      v-else-if="showFilterEmptyState"
      illustration-name="empty-search-md"
      :title="s__('ContinuousDeployment|No environments match your filters')"
      :description="__('To widen your search, change or remove filters above.')"
    >
      <template #actions>
        <gl-button variant="confirm" data-testid="clear-filters-button" @click="clearFilters">
          {{ s__('ContinuousDeployment|Clear filters') }}
        </gl-button>
      </template>
    </gl-empty-state>
    <environment-list
      v-else
      :environments="environments"
      :loading="isListLoading"
      :has-next-page="hasNextPage"
      :is-grid-view="isGridView"
      :loading-more="isLoadingMore"
      @register="openPanel"
      @load-more="loadMore"
    />
    <new-environment-panel
      :open="isPanelOpen"
      :query-variables="queryVariables"
      @close="closePanel"
    />
  </div>
</template>
