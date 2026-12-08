<script>
import { GlButton, GlDrawer, GlTooltipDirective } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { MountingPortal } from 'portal-vue';
import { __, s__ } from '~/locale';
import { DRAWER_Z_INDEX } from '~/lib/utils/constants';
import { getContentWrapperHeight } from '~/lib/utils/dom_utils';
import { focusPanel } from 'ee/agent_artifacts/utils';

// The GA layout's side panel: one drawer over the dashboard for every view. The parent
// owns Escape, so GlDrawer's close button, whose event also fires on Escape, stays hidden
// and the header draws its own. It mounts on the body because the page's content area is a
// size container, which would otherwise size and place the fixed drawer.
export default {
  name: 'GovernanceDrawer',
  components: {
    GlButton,
    GlDrawer,
    MountingPortal,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    title: {
      type: String,
      required: true,
    },
    subtitle: {
      type: String,
      required: false,
      default: null,
    },
    showBack: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['back', 'close'],
  data() {
    return {
      isMaximized: false,
      maximizedWidth: null,
      titleId: uniqueId('governance-drawer-title-'),
    };
  },
  computed: {
    // In the panel layout the content wrapper sits at the top of its own container, so its offset is 0.
    // Start below the top bar, where the content panels begin on screen.
    drawerHeaderHeight() {
      const panels = document.querySelector('.js-content-panels');
      return panels ? `${panels.getBoundingClientRect().top}px` : getContentWrapperHeight();
    },
    maximizeIcon() {
      return this.isMaximized ? 'minimize' : 'maximize';
    },
    maximizeLabel() {
      return this.isMaximized ? s__('AiGovernance|Back to drawer') : __('Expand');
    },
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- called via $refs by governance_side_panel.vue
    focus() {
      focusPanel(this.$refs.drawer?.$el);
    },
    // Maximized, it fills the content area and leaves the sidebar, which sits above drawers, uncovered.
    toggleMaximized() {
      this.isMaximized = !this.isMaximized;
      const left = document.querySelector('.js-content-panels')?.getBoundingClientRect().left;
      this.maximizedWidth = this.isMaximized && left > 0 ? `calc(100vw - ${left}px)` : null;
    },
  },
  DRAWER_Z_INDEX,
};
</script>

<template>
  <mounting-portal mount-to="body" append>
    <gl-drawer
      ref="drawer"
      open
      :header-height="drawerHeaderHeight"
      :z-index="$options.DRAWER_Z_INDEX"
      header-sticky
      :aria-labelledby="titleId"
      class="[&_.gl-drawer-close-button]:gl-hidden"
      :class="{ '!gl-w-full': !maximizedWidth, 'md:!gl-w-1/2': !isMaximized }"
      :style="maximizedWidth ? { width: maximizedWidth } : null"
      data-testid="governance-drawer"
    >
      <template #title>
        <div class="gl-flex gl-w-full gl-items-start gl-gap-3">
          <div class="gl-min-w-0 gl-grow">
            <gl-button
              v-if="showBack"
              variant="link"
              icon="arrow-left"
              class="gl-mb-3"
              data-testid="governance-drawer-back"
              @click="$emit('back')"
            >
              {{ __('Back') }}
            </gl-button>
            <h2
              :id="titleId"
              class="gl-heading-3 gl-mb-0 gl-wrap-anywhere"
              data-testid="governance-drawer-title"
            >
              {{ title }}
            </h2>
            <p
              v-if="subtitle"
              class="gl-mb-0 gl-mt-1 gl-text-sm gl-text-subtle"
              data-testid="governance-drawer-subtitle"
            >
              {{ subtitle }}
            </p>
          </div>

          <div class="gl-flex gl-shrink-0 gl-items-center gl-gap-2">
            <gl-button
              v-gl-tooltip.bottom="maximizeLabel"
              category="tertiary"
              size="small"
              :icon="maximizeIcon"
              :aria-label="maximizeLabel"
              data-testid="governance-drawer-maximize"
              @click="toggleMaximized"
            />
            <gl-button
              v-gl-tooltip.bottom="__('Close')"
              category="tertiary"
              size="small"
              icon="close"
              :aria-label="__('Close')"
              data-testid="governance-drawer-close"
              @click="$emit('close')"
            />
          </div>
        </div>
      </template>

      <!-- Views lay out with @*/panel: utilities, as they do in the split panel. -->
      <div class="gl-@container/panel" data-testid="governance-drawer-body">
        <slot />
      </div>
    </gl-drawer>
  </mounting-portal>
</template>
