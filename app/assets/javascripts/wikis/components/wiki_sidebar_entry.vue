<script>
import { GlIcon, GlButton, GlCollapse, GlNavItem } from '@gitlab/ui';
import { escape, uniqueId } from 'lodash-es';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';
import { __, s__, sprintf } from '~/locale';
import SafeHtml from '~/vue_shared/directives/safe_html';
import { withBackUrl } from '../utils';

export default {
  name: 'WikiSidebarEntry',
  components: {
    GlIcon,
    GlButton,
    GlCollapse,
    GlNavItem,
    LocalStorageSync,
  },
  directives: {
    SafeHtml,
  },
  inject: ['canCreate', 'wikiSidebarTree'],
  props: {
    page: {
      type: Object,
      required: true,
    },
    searchTerm: {
      type: String,
      default: '',
      required: false,
    },
    hasFolders: {
      type: Boolean,
      default: true,
      required: false,
    },
  },
  emits: ['focus-parent'],
  data() {
    return {
      isCollapsed: false,
      childListId: uniqueId('wiki-sidebar-group-'),
    };
  },
  computed: {
    plusButtonTooltip() {
      return sprintf(s__('Wiki|Create a new page under "%{page_title}"'), {
        page_title: this.page.title,
      });
    },
    createChildUrl() {
      return withBackUrl(`${this.page.path}/{new_page_title}?view=create`);
    },
    isCurrentPage() {
      return this.page.path === window.location.pathname;
    },
    isTabStop() {
      return this.wikiSidebarTree.tabStopSlug === this.page.slug;
    },
    isFolderWithoutPage() {
      return this.page.hasPage === false && this.page.children.length > 0;
    },
    toggleLabel() {
      const label = this.isCollapsed
        ? __('Expand %{accessibleLabel}')
        : __('Collapse %{accessibleLabel}');
      return sprintf(label, { accessibleLabel: this.pageTitle }, false);
    },
    pageTitle() {
      if (this.page.slug === 'home' && this.page.title.toLowerCase() === 'home') {
        return s__('Wiki|Home');
      }
      return this.page.title;
    },
    pageIcon() {
      if (this.page.slug === 'home') return 'home';
      if (this.page.children.length) return this.isCollapsed ? 'folder' : 'folder-open';
      return 'document';
    },
  },
  watch: {
    isCollapsed(collapsed) {
      if (collapsed && this.wikiSidebarTree.tabStopSlug?.startsWith(`${this.page.slug}/`)) {
        this.wikiSidebarTree.setActiveSlug(this.page.slug);
      }
    },
  },
  methods: {
    toggleCollapsed() {
      this.isCollapsed = !this.isCollapsed;
    },
    focusLink() {
      this.$refs.link.$el.focus();
    },
    onArrowRight() {
      if (!this.page.children.length) return;

      if (this.isCollapsed) {
        this.isCollapsed = false;
      } else {
        this.$refs.childList.querySelector('.js-wiki-sidebar-entry-link').focus();
      }
    },
    onArrowLeft() {
      if (this.page.children.length && !this.isCollapsed) {
        this.isCollapsed = true;
      } else {
        this.$emit('focus-parent');
      }
    },
    onItemClick() {
      if (this.isFolderWithoutPage) this.toggleCollapsed();
    },
    highlight(text) {
      if (!this.searchTerm) {
        return escape(text);
      }

      const escapedText = escape(text);
      const regex = new RegExp(`(${this.searchTerm})`, 'i');
      return `${escapedText.replace(
        regex,
        (match) => `<span class="gl-bg-status-warning">${match}</span>`,
      )}`;
    },
  },
  safeHtmlConfig: { ALLOWED_TAGS: ['span'] },
};
</script>
<template>
  <li dir="auto" role="none" :data-testid="page.children.length ? 'wiki-directory-content' : ''">
    <local-storage-sync v-model="isCollapsed" :storage-key="`wiki:${page.path}:collapsed`" />
    <div
      class="wiki-list gl-relative gl-mb-px"
      data-testid="wiki-list"
      @keydown.right.exact.prevent="onArrowRight"
      @keydown.left.exact.prevent="onArrowLeft"
      @focusin="wikiSidebarTree.setActiveSlug(page.slug)"
    >
      <gl-button
        v-if="page.children.length && !isFolderWithoutPage"
        icon="chevron-right"
        size="small"
        category="tertiary"
        class="gl-absolute gl-left-0 gl-top-1 gl-z-1 gl-transition-all motion-reduce:gl-transition-none"
        :class="{ 'gl-rotate-90': !isCollapsed }"
        :aria-label="toggleLabel"
        aria-hidden="true"
        tabindex="-1"
        data-testid="wiki-sidebar-entry-collapser"
        @click="toggleCollapsed"
      />
      <gl-nav-item
        ref="link"
        class="wiki-nav-item js-wiki-sidebar-entry-link !gl-items-start !gl-gap-2"
        :href="isFolderWithoutPage ? null : page.path"
        :selected="isCurrentPage"
        role="treeitem"
        :tabindex="isTabStop ? 0 : -1"
        :aria-expanded="page.children.length ? String(!isCollapsed) : null"
        :aria-owns="page.children.length ? childListId : null"
        :aria-label="page.children.length ? pageTitle : null"
        :data-qa-page-name="pageTitle"
        :data-testid="page.children.length ? 'wiki-dir-page-link' : 'wiki-page-link'"
        @click="onItemClick"
      >
        <template v-if="hasFolders" #icon>
          <gl-icon
            v-if="isFolderWithoutPage"
            name="chevron-right"
            class="gl-relative -gl-left-2 gl-transition-all motion-reduce:gl-transition-none"
            :class="{ 'gl-rotate-90': !isCollapsed }"
            data-testid="wiki-sidebar-entry-collapser"
          />
          <span v-else data-testid="wiki-sidebar-entry-chevron-space"></span>
        </template>
        <span class="gl-flex gl-items-start gl-gap-3 gl-py-2" :class="{ '-gl-ml-2': hasFolders }">
          <gl-icon :name="pageIcon" class="gl-shrink-0" data-testid="wiki-sidebar-entry-icon" />
          <span
            v-safe-html:[$options.safeHtmlConfig]="highlight(pageTitle)"
            class="gl-line-clamp-3 gl-leading-16 gl-break-anywhere"
          ></span>
        </span>
        <template v-if="canCreate" #end>
          <span></span>
        </template>
      </gl-nav-item>
      <gl-button
        v-if="canCreate"
        icon="doc-new"
        size="small"
        category="tertiary"
        data-testid="wiki-list-create-child-button"
        :href="createChildUrl"
        class="wiki-list-create-child-button has-tooltip gl-absolute gl-right-0 gl-top-1"
        :title="plusButtonTooltip"
        :aria-label="plusButtonTooltip"
        aria-hidden="true"
        tabindex="-1"
      />
    </div>
    <span v-if="page.children.length">
      <gl-collapse :visible="!isCollapsed">
        <ul
          :id="childListId"
          ref="childList"
          dir="auto"
          role="group"
          class="!gl-pl-6"
          :inert="isCollapsed || null"
        >
          <wiki-sidebar-entry
            v-for="child in page.children"
            :key="child.slug"
            :page="child"
            :search-term="searchTerm"
            @focus-parent="focusLink"
          />
        </ul>
      </gl-collapse>
    </span>
  </li>
</template>
