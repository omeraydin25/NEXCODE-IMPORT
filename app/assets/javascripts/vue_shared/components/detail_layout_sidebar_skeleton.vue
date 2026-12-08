<script>
export default {
  name: 'DetailLayoutSidebarSkeleton',
  attributes: 6,
};
</script>

<template>
  <div class="gl-flex gl-flex-col gl-gap-6" aria-hidden="true">
    <div v-for="i in $options.attributes" :key="i" class="gl-flex gl-flex-col gl-gap-3">
      <div class="gl-animate-skeleton-loader gl-h-3 gl-w-1/5 gl-rounded-base"></div>
      <div class="gl-animate-skeleton-loader gl-h-4 gl-max-w-full gl-rounded-base"></div>
    </div>
  </div>
</template>
