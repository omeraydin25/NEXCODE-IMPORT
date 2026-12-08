<script>
import { GlButton } from '@gitlab/ui';

export default {
  name: 'ShowMore',
  components: { GlButton },
  props: {
    limit: {
      required: true,
      type: Number,
    },
    items: {
      required: true,
      type: Array,
    },
  },
  data() {
    return { showMore: false };
  },
  computed: {
    listedItems() {
      return this.showMore ? this.items : this.items.slice(0, this.limit);
    },
    biggerThanLimit() {
      return this.items.length > this.limit;
    },
  },
  methods: {
    toggle() {
      this.showMore = !this.showMore;
    },
  },
};
</script>
<template>
  <div>
    <template v-for="(item, i) in listedItems">
      <slot :item="item" :is-last="i + 1 === listedItems.length"></slot>
    </template>
    <gl-button v-if="biggerThanLimit" variant="link" @click="toggle">{{
      showMore ? __('Show less') : __('Show more')
    }}</gl-button>
  </div>
</template>
