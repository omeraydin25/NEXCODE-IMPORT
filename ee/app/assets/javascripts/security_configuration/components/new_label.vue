<script>
import { GlBadge } from '@gitlab/ui';
import UserCalloutDismisser from '~/vue_shared/components/user_callout_dismisser.vue';

export default {
  name: 'NewLabel',
  components: {
    GlBadge,
    UserCalloutDismisser,
  },
  inject: {
    showNewLabels: {
      default: false,
    },
  },
  props: {
    featureName: {
      type: String,
      required: true,
    },
    dismissOnShow: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      wasShown: false,
    };
  },
  mounted() {
    if (!this.dismissOnShow) return;

    this.unwatchShouldShow = this.$refs.dismisser?.$watch(
      'shouldShowCallout',
      (shouldShow) => {
        if (!shouldShow) return;

        this.wasShown = true;
        this.$refs.dismisser.dismiss();
      },
      { immediate: true },
    );
  },
  beforeUnmount() {
    this.unwatchShouldShow?.();
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- called through a ref by the parent
    dismiss() {
      if (this.$refs.dismisser?.isDismissed) return;

      this.$refs.dismisser?.dismiss();
    },
  },
};
</script>

<template>
  <user-callout-dismisser v-if="showNewLabels" ref="dismisser" :feature-name="featureName">
    <template #default="{ shouldShowCallout }">
      <gl-badge v-if="shouldShowCallout || wasShown" variant="info" data-testid="new-label">
        {{ __('New') }}
      </gl-badge>
    </template>
  </user-callout-dismisser>
</template>
