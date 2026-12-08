<script>
import { GlAlert, GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { scrollUp } from '~/lib/utils/scroll_utils';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import IndexLayout from '~/vue_shared/components/index_layout.vue';
import PanelActionsPortal from '~/vue_shared/components/panel_actions_portal.vue';
import { WIKI_HISTORY_PER_PAGE, WIKI_PAGE_CHANGE_POINTER_GUARD_MS } from '../constants';
import wikiPageHistoryQuery from '../graphql/wiki_page_history.query.graphql';
import WikiHistoryTable from './wiki_history_table.vue';
import WikiMoreDropdown from './wiki_more_dropdown.vue';

const emptyVersions = () => ({ count: 0, nodes: [], pageInfo: {} });

export default {
  name: 'WikiHistoryApp',
  components: {
    CrudComponent,
    GlAlert,
    GlKeysetPagination,
    GlLoadingIcon,
    IndexLayout,
    PanelActionsPortal,
    WikiHistoryTable,
    WikiMoreDropdown,
  },
  inject: ['queryVariables'],
  data() {
    return {
      versions: emptyVersions(),
      after: null,
      previousCursors: [],
      offset: 0,
      hasError: false,
      shouldFocusTable: false,
      pendingPage: null,
      failedPage: null,
      statusMessage: '',
      isPointerGuarded: false,
    };
  },
  apollo: {
    versions: {
      query: wikiPageHistoryQuery,
      variables() {
        return {
          ...this.queryVariables,
          first: WIKI_HISTORY_PER_PAGE,
          after: this.after,
        };
      },
      update(data) {
        return data.wikiPage?.versions ?? emptyVersions();
      },
      result() {
        if (this.hasError) return;

        this.offset = this.previousCursors.length * WIKI_HISTORY_PER_PAGE;
        this.pendingPage = null;
        if (!this.shouldFocusTable) return;

        this.shouldFocusTable = false;
        scrollUp(this.$el);
        this.guardPointer();
        this.$nextTick(() => {
          this.statusMessage = this.pageStatusMessage();
          this.$refs.table?.focus();
        });
      },
      error(error) {
        const isPageChange = this.shouldFocusTable;

        this.hasError = true;
        this.shouldFocusTable = false;
        Sentry.captureException(error);

        if (isPageChange) {
          scrollUp(this.$el);
          this.guardPointer();
          this.$nextTick(() => this.$refs.alert?.focus());
        }

        if (!this.pendingPage) return;

        this.failedPage = { after: this.after, previousCursors: this.previousCursors };
        ({ after: this.after, previousCursors: this.previousCursors } = this.pendingPage);
        this.pendingPage = null;
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.versions.loading;
    },
    isInitialLoading() {
      return this.isLoading && !this.versions.nodes.length;
    },
    hasPreviousPage() {
      return this.previousCursors.length > 0;
    },
    hasNextPage() {
      return Boolean(this.versions.pageInfo?.hasNextPage);
    },
  },
  beforeUnmount() {
    clearTimeout(this.pointerGuardTimeout);
  },
  methods: {
    pageStatusMessage() {
      const first = this.versions.count - this.offset;
      const last = first - this.versions.nodes.length + 1;
      const total = this.versions.count;

      if (first === last) {
        return sprintf(s__('Wiki|Showing version %{first} of %{total}'), { first, total });
      }

      return sprintf(s__('Wiki|Showing versions %{first} to %{last} of %{total}'), {
        first,
        last,
        total,
      });
    },
    changePage({ after, previousCursors }) {
      this.hasError = false;
      this.failedPage = null;
      this.shouldFocusTable = true;
      this.pendingPage = { after: this.after, previousCursors: this.previousCursors };
      this.after = after;
      this.previousCursors = previousCursors;
    },
    nextPage() {
      if (this.isLoading) return;

      this.changePage({
        after: this.versions.pageInfo.endCursor,
        previousCursors: [...this.previousCursors, this.after],
      });
    },
    previousPage() {
      if (this.isLoading) return;

      this.changePage({
        after: this.previousCursors.at(-1),
        previousCursors: this.previousCursors.slice(0, -1),
      });
    },
    retry() {
      if (this.failedPage) {
        this.changePage(this.failedPage);
        return;
      }

      this.hasError = false;
      this.shouldFocusTable = true;
      this.$apollo.queries.versions.refetch();
    },
    guardPointer() {
      clearTimeout(this.pointerGuardTimeout);
      this.isPointerGuarded = true;
      this.pointerGuardTimeout = setTimeout(() => {
        this.isPointerGuarded = false;
      }, WIKI_PAGE_CHANGE_POINTER_GUARD_MS);
    },
  },
};
</script>

<template>
  <div :class="{ 'gl-pointer-events-none': isPointerGuarded }">
    <div class="gl-sr-only" role="status" data-testid="wiki-history-status">
      {{ statusMessage }}
    </div>

    <panel-actions-portal>
      <wiki-more-dropdown />
    </panel-actions-portal>

    <index-layout :heading="__('History')" :loading="isInitialLoading">
      <template v-if="hasError" #alerts>
        <gl-alert
          ref="alert"
          variant="danger"
          :dismissible="false"
          :primary-button-text="__('Try again')"
          @primary-action="retry"
        >
          {{ s__('Wiki|Could not load the page history.') }}
        </gl-alert>
      </template>

      <crud-component
        v-if="versions.nodes.length"
        :title="__('Versions')"
        icon="history"
        :count="versions.count"
      >
        <wiki-history-table
          ref="table"
          :versions="versions.nodes"
          :total-count="versions.count"
          :offset="offset"
        />
        <template v-if="hasPreviousPage || hasNextPage" #pagination>
          <div class="crud-pagination-container gl-relative">
            <gl-keyset-pagination
              :has-previous-page="hasPreviousPage"
              :has-next-page="hasNextPage"
              :disabled="isLoading"
              @prev="previousPage"
              @next="nextPage"
            />
            <gl-loading-icon
              v-if="isLoading"
              class="gl-absolute gl-left-full gl-top-1/2 gl-ml-3 -gl-translate-y-1/2"
              :label="s__('Wiki|Loading versions')"
            />
          </div>
        </template>
      </crud-component>
    </index-layout>
  </div>
</template>
