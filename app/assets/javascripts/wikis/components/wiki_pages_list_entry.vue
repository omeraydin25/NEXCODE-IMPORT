<script>
import { GlLink } from '@gitlab/ui';
import { s__ } from '~/locale';

export default {
  name: 'WikiPagesListEntry',
  components: {
    GlLink,
  },
  props: {
    page: {
      type: Object,
      required: true,
    },
  },
  computed: {
    isDirectory() {
      return this.page.children.length > 0;
    },
    pageTitle() {
      if (this.page.title === 'home') return s__('Wiki|Home');
      return this.page.title;
    },
  },
};
</script>

<template>
  <li v-if="isDirectory" dir="auto" data-testid="wiki-directory-content">
    <div class="gl-mb-3">
      <gl-link
        :href="page.path"
        :data-qa-page-name="page.title"
        class="gl-str-truncated"
        data-testid="wiki-dir-page-link"
      >
        {{ pageTitle }}
      </gl-link>
    </div>
    <ul class="!gl-pl-5">
      <wiki-pages-list-entry v-for="child in page.children" :key="child.slug" :page="child" />
    </ul>
  </li>
  <li v-else dir="auto">
    <gl-link :href="page.path" :data-qa-page-name="page.slug" data-testid="wiki-page-link">
      {{ pageTitle }}
    </gl-link>
  </li>
</template>
