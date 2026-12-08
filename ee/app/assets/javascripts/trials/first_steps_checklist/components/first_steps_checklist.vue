<script>
import { GlButton } from '@gitlab/ui';
import UserGroupCalloutDismisser from '~/vue_shared/components/user_group_callout_dismisser.vue';
import Tracking from '~/tracking';
import { EXPERIMENT_NAME } from '../constants';

export default {
  name: 'FirstStepsChecklist',
  components: {
    GlButton,
    UserGroupCalloutDismisser,
  },
  mixins: [Tracking.mixin({ category: EXPERIMENT_NAME, experiment: EXPERIMENT_NAME })],
  props: {
    groupId: {
      type: [String, Number],
      required: true,
    },
    dismissFeatureName: {
      type: String,
      required: true,
    },
  },
  mounted() {
    // With skip-query the slot's visibility is settled before mount, so this fires once.
    if (this.$refs.checklistCard) this.track('render_checklist');
  },
  methods: {
    onDismiss(dismiss) {
      this.track('dismiss_checklist');
      dismiss();
    },
  },
};
</script>

<template>
  <user-group-callout-dismisser :group-id="groupId" :feature-name="dismissFeatureName" skip-query>
    <template #default="{ dismiss, shouldShowCallout }">
      <div
        v-if="shouldShowCallout"
        ref="checklistCard"
        class="gl-border gl-rounded-2xl gl-border-subtle gl-bg-subtle gl-p-5"
        data-testid="trial-first-steps-checklist"
      >
        <div class="gl-flex gl-items-center gl-justify-between gl-gap-5">
          <h2 class="gl-heading-4 gl-m-0">
            {{ s__('TrialFirstSteps|Get started with your trial') }}
          </h2>
          <gl-button
            category="tertiary"
            size="small"
            icon="close"
            :aria-label="__('Dismiss')"
            data-testid="trial-first-steps-checklist-close"
            @click="onDismiss(dismiss)"
          />
        </div>
      </div>
    </template>
  </user-group-callout-dismisser>
</template>
