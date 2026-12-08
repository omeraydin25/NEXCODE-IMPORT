<script>
import emptyStateSvgPath from '@gitlab/svgs/dist/illustrations/empty-state/empty-search-md.svg';
import { GlEmptyState } from '@gitlab/ui';
import { __, sprintf } from '~/locale';

export const TYPES = {
  search: 'search',
  filter: 'filter',
};

export default {
  name: 'EmptyResult',
  components: {
    GlEmptyState,
  },
  props: {
    type: {
      type: String,
      required: false,
      default: TYPES.search,
      validator: (type) => Object.values(TYPES).includes(type),
    },
    search: {
      type: String,
      required: false,
      default: '',
    },
    searchMinimumLength: {
      type: Number,
      required: false,
      default: 0,
    },
    searchHint: {
      type: String,
      required: false,
      default: '',
    },
    svgHeight: {
      type: Number,
      required: false,
      default: 144,
    },
  },
  computed: {
    title() {
      return this.type === TYPES.search ? __('No results found') : __('No results found');
    },
    description() {
      if (this.search.length < this.searchMinimumLength) {
        return sprintf(__('Search must be at least %{searchMinimumLength} characters.'), {
          searchMinimumLength: this.searchMinimumLength,
        });
      }

      const description =
        this.type === TYPES.search
          ? __('Edit your search and try again.')
          : __('To widen your search, change or remove filters above.');

      return this.searchHint ? `${description} ${this.searchHint}` : description;
    },
  },
  emptyStateSvgPath,
};
</script>

<template>
  <gl-empty-state
    :svg-path="$options.emptyStateSvgPath"
    :svg-height="svgHeight"
    :title="title"
    :description="description"
  />
</template>
