<script>
import { GlButton, GlFormCheckbox, GlTruncate, GlTooltipDirective } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';

export default {
  name: 'AnalyticsDashboardWorkforceUnitPickerItem',
  components: {
    GlButton,
    GlFormCheckbox,
    GlTruncate,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    value: {
      type: String,
      required: true,
    },
    text: {
      type: String,
      required: true,
    },
    selected: {
      type: Boolean,
      required: false,
      default: false,
    },
    indeterminate: {
      type: Boolean,
      required: false,
      default: false,
    },
    // A row covered by a selected ancestor is shown checked but cannot be changed.
    disabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    expandable: {
      type: Boolean,
      required: false,
      default: false,
    },
    expanded: {
      type: Boolean,
      required: false,
      default: false,
    },
    depth: {
      type: Number,
      required: false,
      default: 0,
    },
    // Tree level announced to screen readers. Null outside the tree, as in search results.
    level: {
      type: Number,
      required: false,
      default: null,
    },
    parentName: {
      type: String,
      required: false,
      default: null,
    },
  },
  emits: ['toggle-expanded'],
  computed: {
    // A listbox option cannot carry aria-level or aria-expanded, so its name states them.
    treeState() {
      if (!this.level) return null;

      let template = s__('AnalyticsDashboards|Level %{level}');
      if (this.expandable) {
        template = this.expanded
          ? s__('AnalyticsDashboards|Level %{level}, expanded')
          : s__('AnalyticsDashboards|Level %{level}, collapsed');
      }

      return sprintf(template, { level: this.level });
    },
  },
};
</script>

<template>
  <div
    class="gl-flex gl-min-h-6 gl-items-center"
    :data-row-value="value"
    :data-testid="`workforce-unit-picker-item-${value}`"
  >
    <!-- One connector line per level, tying the row to the parents above it. -->
    <span
      v-for="connector in depth"
      :key="connector"
      class="gl-border-l gl-ml-3 gl-w-3 gl-shrink-0 gl-self-stretch gl-border-l-default"
      data-testid="workforce-unit-picker-connector"
    ></span>

    <!-- Reserve the chevron's width so rows without one stay aligned. A disabled listbox option
         puts pointer-events: none on its whole content, so opt the chevron back in: a row locked
         by a selected ancestor should still be browsable. -->
    <span class="gl-pointer-events-auto gl-flex gl-w-6 gl-shrink-0 gl-justify-center">
      <!-- A pointer shortcut only: controls inside an option are not announced, so keyboard and
           screen reader users expand with the Right and Left arrow keys instead. -->
      <gl-button
        v-if="expandable"
        category="tertiary"
        size="small"
        :icon="expanded ? 'chevron-down' : 'chevron-right'"
        aria-hidden="true"
        tabindex="-1"
        @click.stop="$emit('toggle-expanded')"
      />
    </span>

    <!-- The listbox option handles selection and announces it, so this checkbox is presentational.
         Its label carries an 8px bottom margin for stacked lists, so cancel that. -->
    <gl-form-checkbox
      class="analytics-dashboards-picker-item-checkbox gl-pointer-events-none -gl-mb-3 gl-min-w-0 gl-grow"
      :checked="selected"
      :indeterminate="indeterminate"
      :disabled="disabled"
      aria-hidden="true"
      tabindex="-1"
    >
      <span class="gl-pointer-events-auto gl-min-w-0" @click.prevent>
        <gl-truncate :text="text" with-tooltip data-testid="workforce-unit-picker-item-name" />
      </span>
    </gl-form-checkbox>

    <span v-if="treeState" class="gl-sr-only" data-testid="workforce-unit-picker-item-state">
      {{ treeState }}
    </span>

    <span
      v-if="parentName"
      v-gl-tooltip
      :title="parentName"
      class="gl-ml-auto gl-max-w-3/8 gl-shrink-0 gl-truncate gl-pl-3 gl-text-sm gl-text-subtle"
      data-testid="workforce-unit-picker-item-parent"
    >
      {{ parentName }}
    </span>
  </div>
</template>
