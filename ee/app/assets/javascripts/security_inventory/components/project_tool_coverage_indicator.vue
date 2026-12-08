<script>
import { GlBadge, GlPopover } from '@gitlab/ui';
import { itemValidator, visibleScannerGroups } from 'ee/security_inventory/utils';
import {
  SCANNER_TYPES,
  TOOL_ENABLED,
  TOOL_FAILED,
  TOOL_STALE,
  CONTAINER_SCANNING_FOR_REGISTRY_KEY,
} from '../constants';
import ProjectToolCoverageDetails from './project_tool_coverage_details.vue';

export default {
  name: 'ProjectToolCoverageIndicator',
  components: { GlBadge, GlPopover, ProjectToolCoverageDetails },
  props: {
    item: {
      type: Object,
      required: true,
      validator: (value) => itemValidator(value),
    },
  },
  computed: {
    itemUniqueId() {
      return this.item.fullPath.replaceAll('/', '-');
    },
    scannerGroups() {
      return visibleScannerGroups();
    },
  },
  methods: {
    getRelevantScannerData(scannerTypes) {
      return scannerTypes.map((type) => {
        if (type === CONTAINER_SCANNING_FOR_REGISTRY_KEY) {
          return {
            analyzerType: type,
            status: this.item.containerScanningForRegistryEnabled ? TOOL_ENABLED : 'DEFAULT',
          };
        }

        const existingScanner = this.item.analyzerStatuses.find(
          (scanner) => scanner.analyzerType === type,
        );

        const defaultType = { analyzerType: type };
        return existingScanner || defaultType;
      });
    },
    scannerStyling(scannerTypes) {
      const relevantScanner = this.getRelevantScannerData(scannerTypes);
      if (relevantScanner.some((status) => status.status === TOOL_FAILED)) {
        return { variant: 'danger', class: 'gl-border-red-600' };
      }
      if (relevantScanner.some((status) => status.status === TOOL_STALE)) {
        return { variant: 'neutral', class: 'gl-border-gray-200' };
      }
      if (relevantScanner.some((status) => status.status === TOOL_ENABLED)) {
        return { variant: 'success', class: 'gl-border-transparent' };
      }
      return {
        variant: 'neutral',
        class: '!gl-bg-default !gl-text-neutral-600 gl-border-gray-200 gl-border-dashed',
      };
    },
    getToolCoverageTitle(key) {
      return SCANNER_TYPES[key].name;
    },
    getLabel(key) {
      return SCANNER_TYPES[key].textLabel;
    },
  },
};
</script>

<template>
  <div class="gl-flex gl-flex-row gl-flex-wrap gl-gap-2">
    <div
      v-for="(value, key) in scannerGroups"
      :id="`tool-coverage-${key}-${itemUniqueId}-container`"
      :key="key"
    >
      <gl-badge
        :id="`tool-coverage-${key}-${itemUniqueId}`"
        tag="button"
        type="button"
        v-bind="scannerStyling(value)"
        class="gl-border gl-w-8 gl-text-xs gl-font-bold focus-visible:gl-focus"
        :data-testid="`badge-${key}-${itemUniqueId}`"
      >
        {{ getLabel(key) }}
      </gl-badge>
      <gl-popover
        :css-classes="['gl-max-w-full']"
        :title="getToolCoverageTitle(key)"
        :target="`tool-coverage-${key}-${itemUniqueId}`"
        :container="`tool-coverage-${key}-${itemUniqueId}-container`"
        :data-testid="`popover-${key}-${itemUniqueId}`"
      >
        <project-tool-coverage-details
          :security-scanner="getRelevantScannerData(value)"
          :full-path="item.fullPath"
        />
      </gl-popover>
    </div>
  </div>
</template>
