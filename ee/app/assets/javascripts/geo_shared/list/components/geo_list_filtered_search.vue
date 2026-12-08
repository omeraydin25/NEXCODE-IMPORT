<script>
import { GlFilteredSearch } from '@gitlab/ui';
import { isEqual } from 'lodash-es';

export default {
  name: 'GeoListFilteredSearch',
  components: {
    GlFilteredSearch,
  },
  inject: {
    filteredSearchTokens: {
      type: Array,
      default: [],
    },
  },
  props: {
    activeFilters: {
      type: Array,
      required: false,
      default: () => [],
    },
    filteredSearchOptionLabel: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['search'],
  methods: {
    handleSubmit(val) {
      if (isEqual(this.activeFilters, val)) return;

      this.$emit('search', val);
    },
  },
};
</script>

<template>
  <gl-filtered-search
    :value="activeFilters"
    :available-tokens="filteredSearchTokens"
    :search-text-option-label="filteredSearchOptionLabel"
    terms-as-tokens
    :placeholder="__('Search or filter results…')"
    @submit="handleSubmit"
  />
</template>
