<script>
import { GlButton, GlCollapse, GlIcon, GlNavItem } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { getPanelElement } from '~/lib/utils/panels';
import {
  getActiveHeadingIndex,
  mapHeadingPositionsToScrollTops,
} from '../utils/page_navigation_utils';
import { flattenHeadings } from '../utils';

const CONTENT_SELECTOR = '.js-wiki-page-content';
const INDENT_CLASSES = ['', '!gl-pl-6', '!gl-pl-7', '!gl-pl-8', '!gl-pl-9', '!gl-pl-10'];

export default {
  name: 'TableOfContents',
  components: {
    GlButton,
    GlCollapse,
    GlIcon,
    GlNavItem,
  },
  props: {
    headings: {
      type: Array,
      required: true,
    },
  },
  data() {
    return {
      isExpanded: false,
      collapseId: uniqueId('wiki-table-of-contents-'),
      titleId: uniqueId('wiki-table-of-contents-title-'),
      activeId: null,
    };
  },
  computed: {
    items() {
      return flattenHeadings(this.headings);
    },
  },
  watch: {
    headings() {
      this.$nextTick(this.measureHeadings);
    },
    activeId() {
      this.$nextTick(this.keepActiveItemInView);
    },
  },
  created() {
    this.scrollContainer = null;
    this.headingElements = [];
    this.headingPositions = [];
    this.preventScrollUpdates = false;
    this.frame = null;
  },
  mounted() {
    this.scrollContainer = getPanelElement(this.$el);
    this.scrollTarget().addEventListener('scroll', this.scheduleUpdate, { passive: true });
    this.scrollTarget().addEventListener('scrollend', this.onScrollEnd);

    const content = document.querySelector(CONTENT_SELECTOR);
    if (content && typeof ResizeObserver !== 'undefined') {
      this.resizeObserver = new ResizeObserver(() => {
        this.measureHeadings();
      });
      this.resizeObserver.observe(content);
    }

    this.measureHeadings();
  },
  beforeUnmount() {
    cancelAnimationFrame(this.frame);
    this.scrollTarget().removeEventListener('scroll', this.scheduleUpdate);
    this.scrollTarget().removeEventListener('scrollend', this.onScrollEnd);
    this.resizeObserver?.disconnect();
  },
  methods: {
    scrollTarget() {
      return this.scrollContainer || document;
    },
    scrollElement() {
      return this.scrollContainer || document.documentElement;
    },
    findHeadingElement(id) {
      return document.getElementById(`user-content-${id}`) || document.getElementById(id);
    },
    scrollData() {
      const { scrollHeight, clientHeight } = this.scrollElement();

      return {
        headingPositions: this.headingPositions,
        documentScrollHeight: scrollHeight,
        viewportHeight: clientHeight,
      };
    },
    measureHeadings() {
      const scroller = this.scrollElement();
      const offset = this.scrollContainer ? this.scrollContainer.getBoundingClientRect().top : 0;

      this.headingElements = this.items.map(({ id }) => this.findHeadingElement(id));
      this.headingPositions = this.headingElements.map((element) =>
        element ? element.getBoundingClientRect().top - offset + scroller.scrollTop : 0,
      );
      this.updateActiveHeading();
    },
    scheduleUpdate() {
      cancelAnimationFrame(this.frame);
      this.frame = requestAnimationFrame(this.updateActiveHeading);
    },
    updateActiveHeading() {
      if (this.preventScrollUpdates || !this.items.length) return;

      const index = getActiveHeadingIndex({
        documentScrollTop: this.scrollElement().scrollTop,
        ...this.scrollData(),
      });

      this.activeId = this.items[index]?.id ?? null;
    },
    onScrollEnd() {
      this.preventScrollUpdates = false;
      this.updateActiveHeading();
    },
    scrollToHeading(id, event) {
      const index = this.items.findIndex((item) => item.id === id);
      if (index === -1 || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;

      // The link's own jump would land on the heading's real position, which can be past the
      // last scrollable position near the end of the page.
      event.preventDefault();

      const scroller = this.scrollElement();
      const top = mapHeadingPositionsToScrollTops(this.scrollData())[index];
      const maxTop = scroller.scrollHeight - scroller.clientHeight;
      const willScroll = Math.abs(Math.min(top, maxTop) - scroller.scrollTop) >= 1;

      this.activeId = id;
      this.preventScrollUpdates = 'onscrollend' in window && willScroll;
      scroller.scrollTo({ top, behavior: 'auto' });
      window.history.replaceState(null, '', `#${id}`);

      const heading = this.headingElements[index];
      heading?.setAttribute('tabindex', '-1');
      heading?.focus({ preventScroll: true });
    },
    // Scrolls only the list's own scroller (the sticky sidebar), not the page, which
    // `scrollIntoView` would also scroll.
    keepActiveItemInView() {
      const item = this.$refs.list?.querySelector('.gl-nav-item.selected');
      const scroller = this.findListScroller();
      if (!item || !scroller) return;

      const itemRect = item.getBoundingClientRect();
      const scrollerRect = scroller.getBoundingClientRect();
      const { paddingTop, paddingBottom } = getComputedStyle(scroller);
      const visibleTop = scrollerRect.top + (parseFloat(paddingTop) || 0);
      const visibleBottom = scrollerRect.bottom - (parseFloat(paddingBottom) || 0);

      if (itemRect.top < visibleTop) {
        scroller.scrollTop -= visibleTop - itemRect.top;
      } else if (itemRect.bottom > visibleBottom) {
        scroller.scrollTop += itemRect.bottom - visibleBottom;
      }
    },
    findListScroller() {
      let element = this.$refs.list?.parentElement;

      while (element && element !== this.scrollContainer && element !== document.body) {
        if (/auto|scroll/.test(getComputedStyle(element).overflowY)) return element;
        element = element.parentElement;
      }

      return null;
    },
    itemClasses(item) {
      return [
        INDENT_CLASSES[Math.min(item.depth, INDENT_CLASSES.length - 1)],
        { 'gl-font-bold': this.activeId === item.id },
      ];
    },
  },
};
</script>
<template>
  <div data-testid="wiki-table-of-contents">
    <div
      class="gl-rounded-xl gl-border-1 gl-border-solid gl-border-strong gl-p-2 @md:gl-hidden"
      data-testid="wiki-table-of-contents-section"
    >
      <gl-button
        category="tertiary"
        icon="list-bulleted"
        block
        button-text-classes="gl-flex gl-w-full gl-items-center gl-justify-between"
        :aria-expanded="String(isExpanded)"
        :aria-controls="collapseId"
        data-testid="wiki-table-of-contents-toggle"
        @click="isExpanded = !isExpanded"
      >
        {{ __('On this page') }}
        <gl-icon
          :name="isExpanded ? 'chevron-down' : 'chevron-right'"
          data-testid="wiki-table-of-contents-toggle-chevron"
        />
      </gl-button>
      <gl-collapse :id="collapseId" :visible="isExpanded">
        <ul class="gl-m-0 gl-mt-2 gl-list-none gl-p-0 gl-pl-3">
          <li
            v-for="item in items"
            :key="item.id"
            class="gl-mb-1"
            @click="scrollToHeading(item.id, $event)"
          >
            <gl-nav-item
              :href="item.href"
              :selected="activeId === item.id"
              :aria-current="activeId === item.id ? 'location' : null"
              class="before:!-gl-left-4"
              :class="itemClasses(item)"
            >
              {{ item.text }}
            </gl-nav-item>
          </li>
        </ul>
      </gl-collapse>
    </div>
    <nav class="gl-hidden @md:gl-block" :aria-labelledby="titleId">
      <h2 :id="titleId" class="gl-sr-only">{{ __('On this page') }}</h2>
      <ul ref="list" class="gl-border-l gl-m-0 gl-list-none gl-border-subtle gl-p-0 gl-pl-3">
        <li
          v-for="item in items"
          :key="item.id"
          class="gl-mb-1"
          @click="scrollToHeading(item.id, $event)"
        >
          <gl-nav-item
            :href="item.href"
            :selected="activeId === item.id"
            :aria-current="activeId === item.id ? 'location' : null"
            :class="itemClasses(item)"
          >
            {{ item.text }}
          </gl-nav-item>
        </li>
      </ul>
    </nav>
  </div>
</template>
