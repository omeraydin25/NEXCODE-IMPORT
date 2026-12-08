<script>
import { GlFormCheckboxGroup, GlFormCheckbox, GlTooltipDirective } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapState, mapActions } from 'vuex';
import { parseBoolean } from '@gitlab/frontend-utils';
import Tracking from '~/tracking';
import {
  ARCHIVED_TRACKING_NAMESPACE,
  ARCHIVED_TRACKING_LABEL_CHECKBOX,
  ARCHIVED_TRACKING_LABEL_CHECKBOX_LABEL,
  LABEL_DEFAULT_CLASSES,
  INCLUDE_ARCHIVED_FILTER_PARAM,
} from '../../constants';

export default {
  name: 'ArchivedFilter',
  components: {
    GlFormCheckboxGroup,
    GlFormCheckbox,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  computed: {
    ...mapState(['urlQuery']),
    selectedFilter: {
      get() {
        return [parseBoolean(this.urlQuery?.[INCLUDE_ARCHIVED_FILTER_PARAM])];
      },
      set(value) {
        const includeArchived = [...value].pop() ?? false;
        this.setQuery({
          key: INCLUDE_ARCHIVED_FILTER_PARAM,
          value: includeArchived?.toString(),
        });
        this.trackSelectCheckbox(includeArchived);
      },
    },
  },
  methods: {
    ...mapActions(['setQuery']),
    trackSelectCheckbox(value) {
      Tracking.event(ARCHIVED_TRACKING_NAMESPACE, ARCHIVED_TRACKING_LABEL_CHECKBOX, {
        label: ARCHIVED_TRACKING_LABEL_CHECKBOX_LABEL,
        property: value,
      });
    },
  },
  LABEL_DEFAULT_CLASSES,
};
</script>

<template>
  <gl-form-checkbox-group v-model="selectedFilter">
    <div class="gl-mb-2 gl-text-sm gl-font-bold" data-testid="archived-filter-title">
      {{ s__('GlobalSearch|Archived') }}
    </div>
    <gl-form-checkbox
      class="gl-inline-flex gl-w-full gl-grow gl-justify-between"
      :class="$options.LABEL_DEFAULT_CLASSES"
      :value="true"
    >
      <span
        v-gl-tooltip="s__('GlobalSearch|Include search results from archived projects')"
        data-testid="label"
      >
        {{ s__('GlobalSearch|Include archived') }}
      </span>
    </gl-form-checkbox>
  </gl-form-checkbox-group>
</template>
