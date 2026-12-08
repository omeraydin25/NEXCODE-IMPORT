<script>
import { GlBanner } from '@gitlab/ui';
import ChatBubbleSvg from '@gitlab/svgs/dist/illustrations/chat-sm.svg?url';
import LocalStorageSync from '~/vue_shared/components/local_storage_sync.vue';

export default {
  name: 'FeedbackBanner',
  components: {
    GlBanner,
    LocalStorageSync,
  },

  data() {
    return {
      feedbackBannerDismissed: false,
    };
  },

  methods: {
    handleBannerClose() {
      this.feedbackBannerDismissed = true;
    },
  },
  feedbackBannerKey: 'jira_connect_feedback_banner',
  feedbackIssueUrl: 'https://gitlab.com/gitlab-org/gitlab/-/issues/413652',
  buttonAttributes: {
    target: '_blank',
  },
  ChatBubbleSvg,
};
</script>

<template>
  <local-storage-sync v-model="feedbackBannerDismissed" :storage-key="$options.feedbackBannerKey">
    <gl-banner
      v-if="!feedbackBannerDismissed"
      :title="s__('JiraConnect|Tell us what you think!')"
      :button-attributes="$options.buttonAttributes"
      :button-text="__('Give feedback')"
      :button-link="$options.feedbackIssueUrl"
      :dismiss-label="__('Dismiss')"
      :svg-path="$options.ChatBubbleSvg"
      @close="handleBannerClose"
    >
      <p>
        {{
          s__(
            'JiraConnect|We would love to learn more about your experience with the GitLab for Jira Cloud App.',
          )
        }}
      </p>
    </gl-banner>
  </local-storage-sync>
</template>
