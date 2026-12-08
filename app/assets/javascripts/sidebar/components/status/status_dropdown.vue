<script>
import { GlCollapsibleListbox } from '@gitlab/ui';
import { __ } from '~/locale';
import { statusDropdownOptions } from '../../constants';

export default {
  name: 'StatusDropdown',
  components: {
    GlCollapsibleListbox,
  },
  data() {
    return {
      selectedValue: undefined,
    };
  },
  computed: {
    dropdownText() {
      const selected = this.$options.statusDropdownOptions.find(
        (option) => option.value === this.selectedValue,
      );
      return selected?.text || __('Select state');
    },
  },
  methods: {
    handleReset() {
      this.selectedValue = undefined;
    },
  },
  statusDropdownOptions,
};
</script>
<template>
  <div>
    <input type="hidden" name="update[state_event]" :value="selectedValue" />
    <gl-collapsible-listbox
      v-model="selectedValue"
      block
      :header-text="__('Change state')"
      :reset-button-label="__('Reset')"
      :toggle-text="dropdownText"
      :items="$options.statusDropdownOptions"
      @reset="handleReset"
    />
  </div>
</template>
