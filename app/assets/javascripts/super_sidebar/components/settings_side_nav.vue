<script>
import { GlButton, GlCollapse, GlIcon, GlNavItem } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { CLICK_MENU_ITEM_ACTION, TRACKING_UNKNOWN_PANEL } from '../constants';
import { isNavItemHidden } from '../utils';

const visibleItems = (items) => items.filter((navItem) => !isNavItemHidden(navItem));

export default {
  name: 'SettingsSideNav',
  CLICK_MENU_ITEM_ACTION,
  components: {
    GlButton,
    GlCollapse,
    GlIcon,
    GlNavItem,
  },
  inject: {
    panelType: { default: '' },
  },
  props: {
    item: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      isExpanded: false,
      collapseId: uniqueId('settings-side-nav-collapse-'),
    };
  },
  computed: {
    navItems() {
      return visibleItems(this.item.items);
    },
    links() {
      return this.navItems.filter((navItem) => !navItem.items?.length);
    },
    // Nested sections (e.g. user settings' Access) render as headed groups below the links.
    groups() {
      return this.navItems.flatMap((navItem) => {
        if (!navItem.items?.length) return [];

        const items = visibleItems(navItem.items);
        return items.length ? [{ ...navItem, items }] : [];
      });
    },
    trackingProperty() {
      return this.panelType ? `nav_panel_${this.panelType}` : TRACKING_UNKNOWN_PANEL;
    },
    toggleLabel() {
      return this.item.disclosure_title || this.item.title;
    },
  },
};
</script>

<template>
  <nav class="@md:gl-sticky @md:gl-top-3" :aria-label="item.title" data-testid="settings-side-nav">
    <div
      class="gl-mt-3 gl-rounded-xl gl-border-1 gl-border-solid gl-border-strong gl-p-2 @md:gl-hidden"
      data-testid="settings-side-nav-section"
    >
      <gl-button
        category="tertiary"
        icon="settings"
        block
        button-text-classes="gl-flex gl-w-full gl-items-center gl-justify-between"
        :aria-expanded="String(isExpanded)"
        :aria-controls="collapseId"
        data-testid="settings-side-nav-toggle"
        @click="isExpanded = !isExpanded"
      >
        {{ toggleLabel }}
        <gl-icon
          :name="isExpanded ? 'chevron-down' : 'chevron-right'"
          data-testid="settings-side-nav-toggle-chevron"
        />
      </gl-button>
      <gl-collapse :id="collapseId" :visible="isExpanded">
        <ul class="gl-m-0 gl-mt-2 gl-list-none gl-p-0 gl-pl-3">
          <li v-for="navItem in links" :key="navItem.id" class="gl-mb-1">
            <gl-nav-item
              :href="navItem.link"
              :selected="navItem.is_active"
              :data-track-action="$options.CLICK_MENU_ITEM_ACTION"
              :data-track-label="navItem.id"
              :data-track-property="trackingProperty"
              class="before:!-gl-left-4"
              data-testid="settings-side-nav-collapse-item"
            >
              {{ navItem.title }}
            </gl-nav-item>
          </li>
          <li v-for="group in groups" :key="group.id">
            <div
              :id="`${collapseId}-${group.id}`"
              class="gl-px-3 gl-pb-2 gl-pt-4 gl-text-sm gl-font-semibold gl-text-subtle"
            >
              {{ group.title }}
            </div>
            <ul :aria-labelledby="`${collapseId}-${group.id}`" class="gl-m-0 gl-list-none gl-p-0">
              <li v-for="navItem in group.items" :key="navItem.id" class="gl-mb-1">
                <gl-nav-item
                  :href="navItem.link"
                  :selected="navItem.is_active"
                  :data-track-action="$options.CLICK_MENU_ITEM_ACTION"
                  :data-track-label="navItem.id"
                  :data-track-property="trackingProperty"
                  class="before:!-gl-left-4"
                  data-testid="settings-side-nav-collapse-item"
                >
                  {{ navItem.title }}
                </gl-nav-item>
              </li>
            </ul>
          </li>
        </ul>
      </gl-collapse>
    </div>
    <ul
      class="gl-m-0 gl-hidden gl-list-none gl-flex-col gl-gap-1 gl-overflow-y-auto gl-p-0 gl-px-5 gl-pt-3 @md:gl-flex"
      style="max-height: calc(var(--panel-content-inner-height, 100vh) - var(--gl-spacing-scale-5))"
    >
      <li v-for="navItem in links" :key="navItem.id">
        <gl-nav-item
          :href="navItem.link"
          :selected="navItem.is_active"
          :data-track-action="$options.CLICK_MENU_ITEM_ACTION"
          :data-track-label="navItem.id"
          :data-track-property="trackingProperty"
          :show-indicator="false"
          data-testid="settings-side-nav-item"
        >
          {{ navItem.title }}
        </gl-nav-item>
      </li>
      <li v-for="group in groups" :key="group.id" data-testid="settings-side-nav-group">
        <div
          :id="`settings-side-nav-group-${group.id}`"
          class="gl-px-3 gl-pb-2 gl-pt-4 gl-text-sm gl-font-semibold gl-text-subtle"
        >
          {{ group.title }}
        </div>
        <ul
          :aria-labelledby="`settings-side-nav-group-${group.id}`"
          class="gl-m-0 gl-flex gl-list-none gl-flex-col gl-gap-1 gl-p-0"
        >
          <li v-for="navItem in group.items" :key="navItem.id">
            <gl-nav-item
              :href="navItem.link"
              :selected="navItem.is_active"
              :data-track-action="$options.CLICK_MENU_ITEM_ACTION"
              :data-track-label="navItem.id"
              :data-track-property="trackingProperty"
              :show-indicator="false"
              data-testid="settings-side-nav-item"
            >
              {{ navItem.title }}
            </gl-nav-item>
          </li>
        </ul>
      </li>
    </ul>
  </nav>
</template>
