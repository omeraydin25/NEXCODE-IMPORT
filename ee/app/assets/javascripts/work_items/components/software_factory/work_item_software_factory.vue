<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { removeParams, setUrlParams, updateHistory } from '~/lib/utils/url_utility';
import { DETAIL_VIEW_QUERY_PARAM_NAME, SOFTWARE_FACTORY_PANEL } from '~/work_items/constants';
import {
  getRequestedPanel,
  getToggleFromLocalStorage,
  saveToggleToLocalStorage,
} from '~/work_items/utils';
import { SOFTWARE_FACTORY_TITLE } from 'ee/ai/duo_agents_platform/pages/software_factory/constants';
import { SOFTWARE_FACTORY_STATE_IN_FACTORY } from 'ee/work_items/constants';
import { workItemSoftwareFactoryQueryOptions } from 'ee/work_items/graphql/software_factory_query';
import SoftwareFactoryPanel from './software_factory_panel.vue';

const PANEL_CLOSED_STORAGE_KEY = 'work_item_software_factory_panel_closed';

export default {
  name: 'WorkItemSoftwareFactory',
  components: {
    GlButton,
    SoftwareFactoryPanel,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    workItem: {
      type: Object,
      required: true,
    },
    activePanel: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['request-panel'],
  data() {
    return {
      softwareFactory: null,
      shouldFocusPanel: false,
    };
  },
  apollo: {
    softwareFactory: {
      ...workItemSoftwareFactoryQueryOptions,
      update(data) {
        return {
          workItemId: data.workItem?.id,
          state: workItemSoftwareFactoryQueryOptions.update(data),
        };
      },
      error(error) {
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    workItemId() {
      return this.workItem.id;
    },
    isPanelOpen() {
      return this.activePanel === SOFTWARE_FACTORY_PANEL;
    },
    isOtherPanelOpen() {
      return Boolean(this.activePanel) && !this.isPanelOpen;
    },
    isStateLoaded() {
      return this.softwareFactory?.workItemId === this.workItemId;
    },
    isInFactory() {
      return this.isStateLoaded && this.softwareFactory.state === SOFTWARE_FACTORY_STATE_IN_FACTORY;
    },
    isOutsideFactory() {
      return this.isStateLoaded && !this.isInFactory;
    },
  },
  watch: {
    isInFactory(isInFactory) {
      if (isInFactory) this.openByDefault();
    },
    isOutsideFactory(isOutsideFactory) {
      if (isOutsideFactory && this.isPanelOpen) this.closePanel();
    },
    // The work item tree closes every panel when `show` is missing from the URL, so the param
    // has to stay in place while the panel is open.
    isPanelOpen: {
      immediate: true,
      handler(isPanelOpen, wasPanelOpen) {
        if (isPanelOpen) {
          this.addPanelParam();
        } else if (wasPanelOpen) {
          this.removePanelParam({ replace: true });
        }
      },
    },
  },
  created() {
    window.addEventListener('popstate', this.syncPanelFromUrl);
  },
  beforeUnmount() {
    window.removeEventListener('popstate', this.syncPanelFromUrl);
  },
  methods: {
    syncPanelFromUrl() {
      const requestedPanel = getRequestedPanel();

      if (requestedPanel === SOFTWARE_FACTORY_PANEL && this.isInFactory && !this.isPanelOpen) {
        this.openPanel({ focus: false });
      } else if (!requestedPanel && this.isPanelOpen) {
        this.closePanel();
      }
    },
    openByDefault() {
      const requestedPanel = getRequestedPanel();
      if (this.isPanelOpen || this.isOtherPanelOpen) return;
      if (requestedPanel && requestedPanel !== SOFTWARE_FACTORY_PANEL) return;
      if (!requestedPanel && getToggleFromLocalStorage(PANEL_CLOSED_STORAGE_KEY, false)) return;

      this.addPanelParam({ replace: true });
      this.openPanel({ focus: false });
    },
    addPanelParam({ replace = false } = {}) {
      if (getRequestedPanel() === SOFTWARE_FACTORY_PANEL) return;

      updateHistory({
        url: setUrlParams({ [DETAIL_VIEW_QUERY_PARAM_NAME]: SOFTWARE_FACTORY_PANEL }),
        replace,
      });
    },
    removePanelParam({ replace = false } = {}) {
      if (getRequestedPanel() !== SOFTWARE_FACTORY_PANEL) return;

      updateHistory({ url: removeParams([DETAIL_VIEW_QUERY_PARAM_NAME]), replace });
    },
    togglePanel() {
      if (this.isPanelOpen) {
        this.closePanelByUser();
      } else {
        this.openPanelByUser();
      }
    },
    openPanel({ focus }) {
      this.shouldFocusPanel = focus;
      this.$emit('request-panel', SOFTWARE_FACTORY_PANEL);
    },
    openPanelByUser() {
      saveToggleToLocalStorage(PANEL_CLOSED_STORAGE_KEY, false);
      this.openPanel({ focus: true });
    },
    closePanelByUser() {
      saveToggleToLocalStorage(PANEL_CLOSED_STORAGE_KEY, true);
      this.removePanelParam();
      this.closePanel();
    },
    closePanel() {
      this.$emit('request-panel', null);
    },
    closePanelAndFocusButton() {
      this.closePanelByUser();
      this.$refs.toggleButton.$el.focus();
    },
  },
  SOFTWARE_FACTORY_TITLE,
};
</script>

<template>
  <div v-if="isInFactory" class="gl-flex">
    <gl-button
      ref="toggleButton"
      v-gl-tooltip.bottom="$options.SOFTWARE_FACTORY_TITLE"
      category="tertiary"
      size="small"
      icon="flow-ai"
      :selected="isPanelOpen"
      :aria-label="$options.SOFTWARE_FACTORY_TITLE"
      :aria-pressed="String(isPanelOpen)"
      data-testid="software-factory-header-button"
      @click="togglePanel"
    />
    <software-factory-panel
      :open="isPanelOpen"
      :focus-on-open="shouldFocusPanel"
      :work-item="workItem"
      @close="closePanelAndFocusButton"
    />
  </div>
</template>
