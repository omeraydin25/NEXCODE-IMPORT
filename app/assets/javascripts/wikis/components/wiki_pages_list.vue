<script>
import { GlAlert, GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { scrollUp } from '~/lib/utils/scroll_utils';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';
import { escapeFileUrl, joinPaths } from '~/lib/utils/url_utility';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import IndexLayout from '~/vue_shared/components/index_layout.vue';
import {
  WIKI_PAGES_PER_PAGE,
  WIKI_PAGE_CHANGE_POINTER_GUARD_MS,
  WIKI_PAGES_SORT_DIRECTION_ASC,
  WIKI_PAGES_SORT_DIRECTION_DESC,
} from '../constants';
import { sidebarEntriesToTree } from '../utils';
import WikiPagesListEntry from './wiki_pages_list_entry.vue';

export default {
  name: 'WikiPagesList',
  components: {
    GlAlert,
    GlKeysetPagination,
    GlLoadingIcon,
    IndexLayout,
    WikiPagesListEntry,
  },
  mixins: [glSlotsMixin],
  inject: ['wikiPagesQuery', 'containerFullPath', 'wikiBasePath'],
  props: {
    heading: {
      type: String,
      required: true,
    },
    filter: {
      type: String,
      required: true,
    },
    sortDirection: {
      type: String,
      required: true,
      validator: (value) =>
        [WIKI_PAGES_SORT_DIRECTION_ASC, WIKI_PAGES_SORT_DIRECTION_DESC].includes(value),
    },
  },
  data() {
    return {
      wikiPages: { nodes: [], pageInfo: {} },
      after: null,
      previousCursors: [],
      hasError: false,
      shouldFocusList: false,
      pendingPage: null,
      failedPage: null,
      statusMessage: '',
      isPointerGuarded: false,
    };
  },
  apollo: {
    wikiPages: {
      query() {
        return this.wikiPagesQuery;
      },
      variables() {
        return {
          fullPath: this.containerFullPath,
          sort: this.isDescending ? 'PATH_DESC' : 'PATH_ASC',
          filter: this.filter,
          first: WIKI_PAGES_PER_PAGE,
          after: this.after,
        };
      },
      update(data) {
        return data.container?.wikiPages ?? { nodes: [], pageInfo: {} };
      },
      result() {
        if (this.hasError) return;

        this.pendingPage = null;
        if (!this.shouldFocusList) return;

        this.shouldFocusList = false;
        scrollUp(this.$el);
        this.guardPointer();
        this.$nextTick(() => {
          this.statusMessage = this.pageStatusMessage();
          this.$refs.list?.focus({ preventScroll: true });
        });
      },
      error(error) {
        const isPageChange = this.shouldFocusList;

        this.hasError = true;
        this.shouldFocusList = false;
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
    isDescending() {
      return this.sortDirection === WIKI_PAGES_SORT_DIRECTION_DESC;
    },
    isLoading() {
      return this.$apollo.queries.wikiPages.loading;
    },
    isInitialLoading() {
      return this.$apollo.queries.wikiPages.loading && !this.wikiPages.nodes.length;
    },
    entries() {
      return sidebarEntriesToTree(
        this.wikiPages.nodes.map(({ slug, title }) => ({ slug, title, path: this.pagePath(slug) })),
        { sort: false, getPath: this.pagePath },
      );
    },
    hasPreviousPage() {
      return this.previousCursors.length > 0;
    },
    hasNextPage() {
      return Boolean(this.wikiPages.pageInfo?.hasNextPage);
    },
  },
  watch: {
    filter: 'resetPagination',
    sortDirection: 'resetPagination',
  },
  beforeUnmount() {
    clearTimeout(this.pointerGuardTimeout);
  },
  methods: {
    pagePath(slug) {
      return joinPaths(this.wikiBasePath, escapeFileUrl(slug));
    },
    resetPagination() {
      this.after = null;
      this.previousCursors = [];
      this.pendingPage = null;
      this.failedPage = null;
      this.hasError = false;
    },
    changePage({ after, previousCursors }) {
      this.hasError = false;
      this.failedPage = null;
      this.shouldFocusList = true;
      this.pendingPage = { after: this.after, previousCursors: this.previousCursors };
      this.after = after;
      this.previousCursors = previousCursors;
    },
    nextPage() {
      if (this.isLoading) return;

      this.changePage({
        after: this.wikiPages.pageInfo.endCursor,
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
      this.shouldFocusList = true;
      this.$apollo.queries.wikiPages.refetch();
    },
    pageStatusMessage() {
      const first = this.previousCursors.length * WIKI_PAGES_PER_PAGE + 1;
      const last = first + this.wikiPages.nodes.length - 1;

      if (first === last) {
        return sprintf(s__('Wiki|Showing wiki page %{first}'), { first });
      }

      return sprintf(s__('Wiki|Showing wiki pages %{first} to %{last}'), { first, last });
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
  <index-layout
    :heading="heading"
    :loading="isInitialLoading"
    :class="{ 'gl-pointer-events-none': isPointerGuarded }"
  >
    <template v-if="glSlots().actions" #actions>
      <slot name="actions" />
    </template>
    <template v-if="hasError" #alerts>
      <gl-alert
        ref="alert"
        variant="danger"
        :dismissible="false"
        :primary-button-text="__('Try again')"
        @primary-action="retry"
      >
        {{ s__('Wiki|Could not load the wiki pages.') }}
      </gl-alert>
    </template>
    <slot v-if="!entries.length && !hasError" name="empty" />
    <ul
      v-else-if="entries.length"
      ref="list"
      tabindex="-1"
      class="wiki-pages-list content-list"
      data-testid="wiki-pages-list"
    >
      <template v-for="entry in entries">
        <slot name="row" :entry="entry">
          <wiki-pages-list-entry :key="entry.slug" :page="entry" />
        </slot>
      </template>
    </ul>
    <div v-if="hasPreviousPage || hasNextPage" class="gl-mt-5 gl-flex gl-justify-center">
      <div class="gl-relative">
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
          :label="s__('Wiki|Loading pages')"
        />
      </div>
    </div>
    <div class="gl-sr-only" role="status" data-testid="wiki-pages-list-status">
      {{ statusMessage }}
    </div>
  </index-layout>
</template>
