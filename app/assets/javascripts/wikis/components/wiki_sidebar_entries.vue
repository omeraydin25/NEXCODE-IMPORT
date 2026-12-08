<script>
import {
  GlAnimatedSortIcon,
  GlButton,
  GlSkeletonLoader,
  GlSearchBoxByType,
  GlCollapse,
  GlTooltipDirective,
} from '@gitlab/ui';
import { renderGFM } from '~/behaviors/markdown/render_gfm';
import { destroyImageLightbox } from '~/behaviors/markdown/render_image_lightbox';
import axios from '~/lib/utils/axios_utils';
import { __ } from '~/locale';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import PanelSidebarPortal from '~/vue_shared/components/panel_sidebar_portal.vue';
import { WIKI_PAGES_SORT_DIRECTION_ASC, WIKI_PAGES_SORT_DIRECTION_DESC } from '../constants';
import { sidebarEntriesToTree } from '../utils';
import WikiSidebarEntry from './wiki_sidebar_entry.vue';

export default {
  name: 'WikiSidebarEntries',
  components: {
    WikiSidebarEntry,
    GlAnimatedSortIcon,
    GlButton,
    GlSkeletonLoader,
    GlSearchBoxByType,
    GlCollapse,
    LocalStorageSync,
    PanelSidebarPortal,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  inject: ['sidebarPagesApi', 'viewAllPagesPath', 'customSidebarContent'],
  provide() {
    const wikiSidebarTree = {
      setActiveSlug: (slug) => {
        this.activeSlug = slug;
      },
    };
    Object.defineProperty(wikiSidebarTree, 'tabStopSlug', { get: () => this.tabStopSlug });

    return { wikiSidebarTree };
  },
  props: {
    pagesListExpanded: {
      type: Boolean,
      required: false,
      default: true,
    },
  },
  data() {
    return {
      allEntries: [],
      isLoadingContent: false,
      searchTerm: '',
      sortDirection: WIKI_PAGES_SORT_DIRECTION_ASC,
      activeSlug: null,
    };
  },

  computed: {
    hasFolders() {
      return this.allEntries.some((entry) => entry.slug.includes('/'));
    },
    entries() {
      const searchTerm = this.searchTerm.toLowerCase();

      return sidebarEntriesToTree(
        this.allEntries.filter((entry) => entry.title.toLowerCase().includes(searchTerm)),
        { allEntries: this.allEntries, descending: this.isDescending },
      );
    },
    entrySlugs() {
      const collect = (entries) =>
        entries.flatMap((entry) => [entry.slug, ...collect(entry.children)]);
      return collect(this.entries);
    },
    tabStopSlug() {
      const currentSlug = this.allEntries.find(
        (entry) => entry.path === window.location.pathname,
      )?.slug;
      const candidate = this.activeSlug ?? currentSlug;

      return this.entrySlugs.includes(candidate) ? candidate : this.entrySlugs[0];
    },
    isDescending() {
      return this.sortDirection === WIKI_PAGES_SORT_DIRECTION_DESC;
    },
    sortTitle() {
      return this.isDescending ? __('Sort direction: Descending') : __('Sort direction: Ascending');
    },
  },

  async mounted() {
    if (this.$refs.customSidebar) renderGFM(this.$refs.customSidebar);

    this.isLoadingContent = true;
    const { data: entries } = await axios.get(this.sidebarPagesApi);
    this.isLoadingContent = false;

    this.allEntries = entries.filter((entry) => entry.slug !== '_sidebar');
  },
  beforeUnmount() {
    if (this.$refs.customSidebar) destroyImageLightbox(this.$refs.customSidebar);
  },
  methods: {
    visibleEntryLinks() {
      return Array.from(
        this.$refs.pagesList.querySelectorAll('.js-wiki-sidebar-entry-link'),
      ).filter((link) => !link.closest('[inert]'));
    },
    focusFirstEntry() {
      this.visibleEntryLinks()[0]?.focus();
    },
    onEntriesKeydown(event) {
      if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;

      const links = this.visibleEntryLinks();
      const currentEntry = event.target.closest('li');
      const index = links.findIndex((link) => link.closest('li') === currentEntry);
      const targetIndex = {
        ArrowDown: Math.min(index + 1, links.length - 1),
        ArrowUp: Math.max(index - 1, 0),
        Home: 0,
        End: links.length - 1,
      }[event.key];

      if (index === -1 || targetIndex === undefined) return;

      event.preventDefault();
      links[targetIndex].focus();
    },
    toggleSortDirection() {
      this.sortDirection = this.isDescending
        ? WIKI_PAGES_SORT_DIRECTION_ASC
        : WIKI_PAGES_SORT_DIRECTION_DESC;
    },
  },
};
</script>
<template>
  <div class="wiki-pages-list-container">
    <local-storage-sync v-model="sortDirection" storage-key="wiki-sidebar-sort-direction" />
    <panel-sidebar-portal>
      <template #actions>
        <gl-button
          v-if="pagesListExpanded && allEntries.length"
          v-gl-tooltip.bottom
          category="tertiary"
          size="small"
          :title="sortTitle"
          :aria-label="sortTitle"
          class="btn-icon"
          data-testid="wiki-sidebar-sort-button"
          @click="toggleSortDirection"
        >
          <gl-animated-sort-icon :is-on="isDescending" />
        </gl-button>
      </template>
    </panel-sidebar-portal>
    <gl-collapse :visible="pagesListExpanded" data-testid="pages-list-collapse">
      <div v-if="isLoadingContent" class="gl-my-2">
        <gl-skeleton-loader />
      </div>
      <template v-else>
        <gl-search-box-by-type
          v-model.trim="searchTerm"
          :placeholder="s__('Wiki|Search pages')"
          class="gl-my-3"
          @keyup.prevent.stop
          @keydown.down.exact.prevent="focusFirstEntry"
        />
        <ul
          ref="pagesList"
          class="wiki-pages"
          role="tree"
          :aria-label="s__('Wiki|Wiki pages')"
          @keydown="onEntriesKeydown"
        >
          <wiki-sidebar-entry
            v-for="entry in entries"
            :key="entry.slug"
            :page="entry"
            :search-term="searchTerm"
            :has-folders="hasFolders"
          />
        </ul>
        <div v-if="allEntries.length" class="gl-mt-3">
          <gl-button
            category="tertiary"
            size="small"
            data-testid="view-all-pages-button"
            :href="viewAllPagesPath"
          >
            {{ s__('Wiki|View all pages') }}
          </gl-button>
        </div>
        <div v-else class="gl-ml-3 gl-mt-3 gl-text-subtle">
          {{ s__('Wiki|There are no pages in this wiki yet.') }}
        </div>
      </template>
    </gl-collapse>
    <!-- customSidebarContent is sanitized by render_wiki_content() -->
    <div
      v-if="customSidebarContent"
      ref="customSidebar"
      class="wiki-sidebar-custom-content md gl-border-t gl-mt-4 gl-px-3 gl-pb-2 gl-pt-4"
      v-html="customSidebarContent /* eslint-disable-line vue/no-v-html */"
    ></div>
  </div>
</template>
