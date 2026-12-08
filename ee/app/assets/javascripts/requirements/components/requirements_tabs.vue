<script>
import {
  GlBadge,
  GlButton,
  GlDisclosureDropdown,
  GlTabs,
  GlTab,
  GlTooltipDirective,
} from '@gitlab/ui';
import { __ } from '~/locale';
import { filterState } from '../constants';

export default {
  name: 'RequirementsTabs',
  i18n: {
    actionsLabel: __('Actions'),
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  filterState,
  components: {
    GlBadge,
    GlButton,
    GlDisclosureDropdown,
    GlTabs,
    GlTab,
  },
  props: {
    filterBy: {
      type: String,
      required: true,
    },
    requirementsCount: {
      type: Object,
      required: true,
    },
    showCreateForm: {
      type: Boolean,
      required: true,
    },
    canCreateRequirement: {
      type: Boolean,
      required: false,
    },
  },
  emits: [
    'click-export-requirements',
    'click-import-requirements',
    'click-new-requirement',
    'click-tab',
  ],
  computed: {
    isOpenTab() {
      return this.filterBy === filterState.opened;
    },
    isArchivedTab() {
      return this.filterBy === filterState.archived;
    },
    isAllTab() {
      return this.filterBy === filterState.all;
    },
    actionsDropdownItems() {
      return [
        {
          text: __('Export as CSV'),
          action: () => {
            this.$emit('click-export-requirements');
          },
        },
        {
          text: __('Import requirements'),
          action: () => {
            this.$emit('click-import-requirements');
          },
          extraAttrs: {
            class: 'js-import-requirements',
          },
        },
      ];
    },
  },
};
</script>

<template>
  <div class="gl-mt-4 gl-flex gl-flex-col-reverse @sm/panel:gl-mt-0 @sm/panel:gl-flex-row">
    <gl-tabs content-class="gl-p-0" class="gl-flex-1" nav-class="!gl-border-0">
      <gl-tab
        :title-link-attributes="/* eslint-disable @gitlab/vue-no-new-non-primitive-in-template */ {
          'data-testid': 'state-opened',
        } /* eslint-enable @gitlab/vue-no-new-non-primitive-in-template */"
        :active="isOpenTab"
        @click="$emit('click-tab', { filterBy: $options.filterState.opened })"
      >
        <template #title>
          <span>{{ __('Open') }}</span>
          <gl-badge class="gl-tab-counter-badge">{{ requirementsCount.OPENED }}</gl-badge>
        </template>
      </gl-tab>
      <gl-tab
        :title-link-attributes="/* eslint-disable @gitlab/vue-no-new-non-primitive-in-template */ {
          'data-testid': 'state-archived',
        } /* eslint-enable @gitlab/vue-no-new-non-primitive-in-template */"
        :active="isArchivedTab"
        @click="$emit('click-tab', { filterBy: $options.filterState.archived })"
      >
        <template #title>
          <span>{{ __('Archived') }}</span>
          <gl-badge class="gl-tab-counter-badge">{{ requirementsCount.ARCHIVED }}</gl-badge>
        </template>
      </gl-tab>
      <gl-tab
        :title-link-attributes="/* eslint-disable @gitlab/vue-no-new-non-primitive-in-template */ {
          'data-testid': 'state-all',
        } /* eslint-enable @gitlab/vue-no-new-non-primitive-in-template */"
        :active="isAllTab"
        @click="$emit('click-tab', { filterBy: $options.filterState.all })"
      >
        <template #title>
          <span>{{ __('All') }}</span>
          <gl-badge class="gl-tab-counter-badge">{{ requirementsCount.ALL }}</gl-badge>
        </template>
      </gl-tab>
    </gl-tabs>
    <div v-if="isOpenTab && canCreateRequirement" class="gl-flex gl-items-center">
      <gl-button
        category="primary"
        variant="confirm"
        class="js-new-requirement gl-w-full"
        :disabled="showCreateForm"
        @click="$emit('click-new-requirement')"
        >{{ __('New requirement') }}</gl-button
      >
      <gl-disclosure-dropdown
        v-gl-tooltip="$options.i18n.actionsLabel"
        category="tertiary"
        icon="ellipsis_v"
        :items="actionsDropdownItems"
        :disabled="showCreateForm"
        no-caret
        text-sr-only
        class="gl-ml-2"
        :toggle-text="$options.i18n.actionsLabel"
      />
    </div>
  </div>
</template>
