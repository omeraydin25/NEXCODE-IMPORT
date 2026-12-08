<script>
import { GlCollapsibleListbox } from '@gitlab/ui';
import { __ } from '~/locale';
import { subscriptionsDropdownOptions } from '../../constants';

export default {
  name: 'SubscriptionsDropdown',
  subscriptionsDropdownOptions,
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
      const selected = this.$options.subscriptionsDropdownOptions.find(
        (option) => option.value === this.selectedValue,
      );
      return selected?.text || __('Select subscription');
    },
  },
  methods: {
    handleReset() {
      this.selectedValue = undefined;
    },
  },
};
</script>
<template>
  <div>
    <input type="hidden" name="update[subscription_event]" :value="selectedValue" />
    <gl-collapsible-listbox
      v-model="selectedValue"
      block
      :header-text="__('Change subscription')"
      :reset-button-label="__('Reset')"
      :toggle-text="dropdownText"
      :items="$options.subscriptionsDropdownOptions"
      @reset="handleReset"
    />
  </div>
</template>
