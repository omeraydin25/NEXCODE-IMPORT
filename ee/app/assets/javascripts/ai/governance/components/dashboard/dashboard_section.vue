<script>
// Full class strings, so Tailwind finds them in the source.
const GRID_CLASSES = {
  1: '',
  2: '@md/panel:gl-grid-cols-2',
  3: '@md/panel:gl-grid-cols-2 @lg/panel:gl-grid-cols-3',
};

// A titled band of the GA dashboard. The summary tiles scroll to these by id.
export default {
  name: 'DashboardSection',
  props: {
    id: {
      type: String,
      required: true,
    },
    title: {
      type: String,
      required: true,
    },
    description: {
      type: String,
      required: false,
      default: '',
    },
    columns: {
      type: Number,
      required: false,
      default: 3,
      validator: (value) => [1, 2, 3].includes(value),
    },
  },
  computed: {
    headingId() {
      // eslint-disable-next-line @gitlab/require-i18n-strings
      return `${this.id}-heading`;
    },
    gridClass() {
      return GRID_CLASSES[this.columns];
    },
  },
};
</script>

<template>
  <section
    :id="id"
    :aria-labelledby="headingId"
    class="gl-mt-7 gl-scroll-mt-8"
    data-testid="dashboard-section"
  >
    <h2 :id="headingId" class="gl-heading-3 gl-mb-2">{{ title }}</h2>
    <p v-if="description" class="gl-mb-5 gl-text-subtle">{{ description }}</p>
    <div class="gl-grid gl-grid-cols-1 gl-gap-5" :class="gridClass">
      <slot />
    </div>
  </section>
</template>
