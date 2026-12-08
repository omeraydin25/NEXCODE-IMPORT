<script>
import { GlButton } from '@gitlab/ui';

const FEEDBACK_ISSUE_URL = 'https://gitlab.com/gitlab-org/gitlab/-/issues/517386';
const STANDARD_FEEDBACK_ISSUE_URL = 'https://gitlab.com/gitlab-org/gitlab/-/issues/641277';

export default {
  name: 'DuoCodeReviewFeedbackLink',
  components: {
    GlButton,
  },
  props: {
    level: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    feedbackIssueUrl() {
      return this.level === 'standard' ? STANDARD_FEEDBACK_ISSUE_URL : FEEDBACK_ISSUE_URL;
    },
  },
};
</script>

<template>
  <span>
    <span class="gl-mx-2" aria-hidden="true">&middot;</span>
    <gl-button variant="link" :href="feedbackIssueUrl">
      {{ __('Leave feedback') }}
    </gl-button>
  </span>
</template>
