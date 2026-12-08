<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';
import { __ } from '~/locale';
import {
  SCROLL_CONTAINER_SELECTOR,
  sidebarToggleAriaKeyshortcuts,
  sidebarToggleLabel,
  sidebarToggleTooltip,
  syncSidebarSpace,
} from '~/detail_layout_sidebar';
import BaseLayout from './base_layout.vue';
import DetailLayoutSkeleton from './detail_layout_skeleton.vue';
import PanelActionsPortal from './panel_actions_portal.vue';

export default {
  name: 'DetailLayout',
  components: { BaseLayout, DetailLayoutSkeleton, GlButton, PanelActionsPortal },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [glSlotsMixin],
  props: {
    ...BaseLayout.props,
    // Without `sidebarToggle`, a hidden sidebar's content joins the main column. With it, the
    // sidebar collapses, and the toggle shows it again.
    showSidebar: {
      type: Boolean,
      required: false,
      default: true,
    },
    sidebarLabel: {
      type: String,
      required: false,
      default: null,
    },
    // Puts the sidebar before the content in the DOM at every width, so it shows on top when the
    // layout stacks. Keep in sync with `sidebar_first` in Layouts::DetailLayout.
    sidebarFirst: {
      type: Boolean,
      required: false,
      default: false,
    },
    // Adds a show/hide sidebar button to the panel header actions, which emits `toggle-sidebar`.
    // The mod+/ shortcut clicks it, see Shortcuts.toggleDetailLayoutSidebar.
    sidebarToggle: {
      type: Boolean,
      required: false,
      default: false,
    },
    // Keeps the sidebar shown when it stacks under the content on narrow panels, and hides the
    // toggle there.
    keepSidebarWhenStacked: {
      type: Boolean,
      required: false,
      default: false,
    },
    // Keeps a sidebar that only shows a skeleton out of the tab order and the landmarks
    sidebarLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['toggle-sidebar'],
  data() {
    return {
      sidebarId: uniqueId('detail-layout-sidebar-'),
    };
  },
  computed: {
    sidebarAttributes() {
      return {
        id: this.sidebarId,
        class: [
          'gl-detail-layout-sidebar',
          {
            'gl-contents': !this.showSidebar && !this.sidebarToggle,
            'gl-detail-layout-sidebar-no-animation': !this.animateStickyHeader,
          },
        ],
        'data-testid': 'detail-layout-sidebar',
        tabindex: this.showSidebar && !this.sidebarLoading ? 0 : null,
        'aria-label': this.sidebarLoading ? null : this.sidebarLabel || __('Sidebar'),
        'aria-busy': this.sidebarLoading ? 'true' : null,
      };
    },
    sidebarToggleLabel() {
      return sidebarToggleLabel(this.showSidebar);
    },
    sidebarToggleTooltip() {
      return sidebarToggleTooltip(this.showSidebar);
    },
    sidebarToggleAriaKeyshortcuts() {
      return sidebarToggleAriaKeyshortcuts();
    },
  },
  mounted() {
    this.$nextTick(this.setupSidebarSync);
    window.addEventListener('resize', this.scheduleSyncSidebarSpace);
  },
  updated() {
    // The sidebar can render after mount: once loading is done, or when a page adds the slot later.
    this.setupSidebarSync();
  },
  beforeUnmount() {
    cancelAnimationFrame(this.syncFrame);
    this.scrollContainer?.removeEventListener('scroll', this.scheduleSyncSidebarSpace);
    window.removeEventListener('resize', this.scheduleSyncSidebarSpace);
    this.contentResizeObserver?.disconnect();
  },
  methods: {
    // A method rather than a computed: glSlots() is not reactive (see gl_slots_mixin).
    containerClasses() {
      const collapsible = Boolean(this.glSlots().sidebar) && this.sidebarToggle;

      return {
        // A collapsed sidebar keeps its grid column, so the container still has a sidebar
        'gl-detail-layout-container-has-sidebar':
          Boolean(this.glSlots().sidebar) && (this.showSidebar || this.sidebarToggle),
        'gl-detail-layout-container-collapsible': collapsible,
        'gl-detail-layout-sidebar-collapsed': collapsible && !this.showSidebar,
        'gl-detail-layout-keep-sidebar-when-stacked': this.keepSidebarWhenStacked,
      };
    },
    setupSidebarSync() {
      const { sidebar } = this.$refs;
      if (!sidebar || sidebar === this.syncedSidebar) return;

      const scrollContainer = sidebar.closest(SCROLL_CONTAINER_SELECTOR);
      if (!scrollContainer) return;

      this.syncedSidebar = sidebar;

      if (scrollContainer !== this.scrollContainer) {
        // Detach from a previously resolved container so it can't leak a listener.
        this.scrollContainer?.removeEventListener('scroll', this.scheduleSyncSidebarSpace);
        this.scrollContainer = scrollContainer;
        this.scrollContainer.addEventListener('scroll', this.scheduleSyncSidebarSpace, {
          passive: true,
        });

        // Re-measure when content above the sidebar changes height after mount.
        this.contentResizeObserver?.disconnect();
        if (typeof ResizeObserver !== 'undefined') {
          this.contentResizeObserver = new ResizeObserver(this.scheduleSyncSidebarSpace);
          this.contentResizeObserver.observe(this.$el);
        }
      }

      this.syncSidebarSpace();
    },
    onStickyChange() {
      // The sticky header height moves the stuck sidebar without a scroll event.
      this.scheduleSyncSidebarSpace();
    },
    scheduleSyncSidebarSpace() {
      // Coalesce bursts of scroll/resize events into one measurement per frame.
      cancelAnimationFrame(this.syncFrame);
      this.syncFrame = requestAnimationFrame(this.syncSidebarSpace);
    },
    syncSidebarSpace() {
      const { sidebar } = this.$refs;
      if (!sidebar || !this.scrollContainer) return;

      syncSidebarSpace(sidebar, this.scrollContainer);
    },
  },
};
</script>

<template>
  <base-layout
    :heading="heading"
    :heading-tag="headingTag"
    :description="description"
    :page-heading-sr-only="pageHeadingSrOnly"
    :hide-page-heading="hidePageHeading"
    :loading="loading"
    :animate-sticky-header="animateStickyHeader"
    @sticky-change="onStickyChange"
  >
    <template v-for="(_, name) in glSlots()" #[name]="slotProps">
      <slot :name="name" v-bind="slotProps || {}"></slot>
    </template>
    <template v-if="!glSlots()['loading-skeleton']" #loading-skeleton>
      <detail-layout-skeleton
        :sidebar="Boolean(glSlots().sidebar) && showSidebar"
        :widgets="Boolean(glSlots().widgets)"
        :activity="Boolean(glSlots().activity)"
      />
    </template>
    <template #content>
      <panel-actions-portal v-if="sidebarToggle && glSlots().sidebar" trailing>
        <div
          class="gl-flex gl-items-center gl-gap-3"
          :class="{
            'gl-detail-layout-toggle-hidden-when-stacked gl-hidden @md/panel:gl-flex':
              keepSidebarWhenStacked,
          }"
        >
          <span class="gl-border-l gl-h-5"></span>
          <gl-button
            v-gl-tooltip.bottom.html
            :title="sidebarToggleTooltip"
            :aria-label="sidebarToggleLabel"
            :aria-keyshortcuts="sidebarToggleAriaKeyshortcuts"
            :aria-controls="sidebarId"
            category="tertiary"
            :selected="showSidebar"
            icon="sidebar-right"
            size="small"
            class="js-detail-layout-sidebar-toggle"
            data-testid="detail-layout-sidebar-toggle"
            @click="$emit('toggle-sidebar', !showSidebar)"
          />
        </div>
      </panel-actions-portal>
      <div
        class="gl-detail-layout-container"
        :class="containerClasses()"
        data-testid="detail-layout-container"
      >
        <aside
          v-if="glSlots().sidebar && sidebarFirst"
          ref="sidebar"
          v-bind="sidebarAttributes"
          @transitionend.self="scheduleSyncSidebarSpace"
        >
          <slot name="sidebar"></slot>
        </aside>
        <div class="gl-detail-layout-content" data-testid="detail-layout-content">
          <slot></slot>
        </div>
        <aside
          v-if="glSlots().sidebar && !sidebarFirst"
          ref="sidebar"
          v-bind="sidebarAttributes"
          @transitionend.self="scheduleSyncSidebarSpace"
        >
          <slot name="sidebar"></slot>
        </aside>
        <div
          v-if="glSlots().widgets"
          class="gl-detail-layout-widgets"
          data-testid="detail-layout-widgets"
        >
          <slot name="widgets"></slot>
        </div>
        <div
          v-if="glSlots().activity"
          class="gl-detail-layout-activity"
          data-testid="detail-layout-activity"
        >
          <slot name="activity"></slot>
        </div>
      </div>
    </template>
  </base-layout>
</template>
