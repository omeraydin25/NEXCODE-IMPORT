<!-- eslint-disable vue/multi-word-component-names -->
<script>
import PageHeading from '~/vue_shared/components/page_heading.vue';
import CreateForm from '../components/form.vue';

export default {
  name: 'CustomEmojiNew',
  components: {
    PageHeading,
    CreateForm,
  },
  methods: {
    redirectToIndex() {
      this.$router.push('/');
    },
  },
};
</script>

<template>
  <div>
    <page-heading :heading="__('Create new emoji')" />
    <create-form @saved="redirectToIndex" />
  </div>
</template>
