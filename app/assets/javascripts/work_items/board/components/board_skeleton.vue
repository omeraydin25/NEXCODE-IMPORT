<script>
import WorkItemCardSkeleton from './work_item_card_skeleton.vue';

export default {
  name: 'BoardSkeleton',
  components: {
    WorkItemCardSkeleton,
  },
  props: {
    columnCount: {
      type: Number,
      required: false,
      default: 4,
    },
  },
  cardCount: 3,
};
</script>

<template>
  <div role="status" class="gl-flex gl-h-full gl-min-w-full gl-shrink-0 gl-gap-3">
    <span class="gl-sr-only">{{ __('Loading') }}</span>
    <!-- Keep in sync with the column and header classes in board_column.vue and column_header.vue. -->
    <div
      v-for="column in columnCount"
      :key="column"
      aria-hidden="true"
      class="gl-flex gl-h-full gl-w-48 gl-shrink-0 gl-flex-col gl-rounded-xl gl-bg-strong dark:gl-bg-subtle"
      data-testid="board-skeleton-column"
    >
      <div class="gl-flex gl-h-9 gl-items-center gl-px-3">
        <div class="gl-animate-skeleton-loader gl-h-4 gl-w-1/2 gl-rounded-base"></div>
      </div>
      <ul class="gl-m-0 gl-flex gl-list-none gl-flex-col gl-gap-3 gl-px-3 gl-pb-3">
        <work-item-card-skeleton v-for="card in $options.cardCount" :key="card" />
      </ul>
    </div>
  </div>
</template>
