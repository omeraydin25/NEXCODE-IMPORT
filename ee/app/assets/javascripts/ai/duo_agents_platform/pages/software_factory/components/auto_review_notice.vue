<script>
import { GlAlert, GlButton } from '@gitlab/ui';
import { s__ } from '~/locale';

export default {
  name: 'AutoReviewNotice',
  components: {
    GlAlert,
    GlButton,
  },
  props: {
    autoReview: {
      type: Object,
      required: true,
    },
    saving: {
      type: String,
      required: false,
      default: '',
      validator: (value) => ['', 'auto-review', 'decisions'].includes(value),
    },
  },
  emits: ['enable-auto-review', 'enable-decisions'],
  computed: {
    showWarning() {
      return !this.autoReview.enabled;
    },
    showDecisionsNote() {
      return this.autoReview.enabled && !this.autoReview.decisionsEnabled;
    },
    savingAutoReview() {
      return this.saving === 'auto-review';
    },
    savingDecisions() {
      return this.saving === 'decisions';
    },
    canEnableAutoReview() {
      return this.autoReview.canUpdate && this.autoReview.available && !this.autoReview.locked;
    },
    canEnableDecisions() {
      return (
        this.autoReview.canUpdate &&
        this.autoReview.decisionsAvailable &&
        !this.autoReview.decisionsLocked
      );
    },
    blockedText() {
      if (this.canEnableAutoReview) return '';

      if (!this.autoReview.available) {
        return s__(
          'DapSoftwareFactory|GitLab Duo Code Review is not available for this project, so it cannot be turned on.',
        );
      }

      if (this.autoReview.locked) {
        return s__(
          'DapSoftwareFactory|A group or the instance has locked this setting. Ask an Owner or administrator to turn it on.',
        );
      }

      return s__('DapSoftwareFactory|Ask a project Maintainer to turn it on.');
    },
    decisionsBlockedText() {
      if (this.canEnableDecisions) return '';

      if (!this.autoReview.decisionsAvailable) {
        return s__(
          'DapSoftwareFactory|Approval and change requests by GitLab Duo are not available for this project.',
        );
      }

      if (this.autoReview.decisionsLocked) {
        return s__(
          'DapSoftwareFactory|A group or the instance has locked this setting. Ask an Owner or administrator to turn it on.',
        );
      }

      return s__('DapSoftwareFactory|Ask a project Maintainer to turn it on.');
    },
  },
};
</script>

<template>
  <div>
    <gl-alert
      v-if="showWarning"
      variant="warning"
      :title="s__('DapSoftwareFactory|Review will not start')"
      :dismissible="false"
      data-testid="auto-review-warning"
    >
      {{
        s__(
          'DapSoftwareFactory|Review starts when a merge request is opened or updated, but automatic reviews by GitLab Duo are off for this project.',
        )
      }}
      <template v-if="canEnableAutoReview">
        {{ s__('DapSoftwareFactory|Turning on automatic reviews applies straight away.') }}
      </template>
      <template v-else>{{ blockedText }}</template>

      <template v-if="canEnableAutoReview" #actions>
        <gl-button
          class="gl-alert-action"
          size="small"
          variant="confirm"
          :loading="savingAutoReview"
          data-testid="enable-auto-review-button"
          @click="$emit('enable-auto-review')"
        >
          {{ s__('DapSoftwareFactory|Turn on automatic reviews') }}
        </gl-button>
      </template>
    </gl-alert>

    <gl-alert
      v-if="showDecisionsNote"
      variant="warning"
      :title="s__('DapSoftwareFactory|Reviews will have no verdict')"
      :dismissible="false"
      data-testid="auto-review-decisions-note"
    >
      {{
        s__(
          "DapSoftwareFactory|GitLab Duo can't approve or request changes in this project, so the review loop can't count rounds.",
        )
      }}
      <template v-if="canEnableDecisions">
        {{
          s__('DapSoftwareFactory|Turning on approvals and change requests applies straight away.')
        }}
      </template>
      <template v-else>{{ decisionsBlockedText }}</template>

      <template v-if="canEnableDecisions" #actions>
        <gl-button
          class="gl-alert-action"
          size="small"
          variant="confirm"
          :loading="savingDecisions"
          data-testid="enable-decisions-button"
          @click="$emit('enable-decisions')"
        >
          {{ s__('DapSoftwareFactory|Turn on approvals and change requests') }}
        </gl-button>
      </template>
    </gl-alert>
  </div>
</template>
