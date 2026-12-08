<script>
import { GlBadge, GlPopover, GlLink } from '@gitlab/ui';

export default {
  name: 'ObservabilityFeedback',
  components: {
    GlBadge,
    GlPopover,
    GlLink,
  },
  badgeId: 'observability-feedback-badge',
  methods: {
    closeFeedbackPopover() {
      this.$refs.popover?.$emit('close');
    },
  },
  feedbackIssue:
    'https://gitlab.com/gitlab-org/embody-team/experimental-observability/gitlab_o11y/-/issues/37',
};
</script>

<template>
  <div class="gl-mr-5 gl-content-center @sm/panel:gl-flex">
    <button
      :id="$options.badgeId"
      class="gl-rounded-pill gl-border-none gl-bg-transparent gl-p-0 gl-leading-0"
    >
      <gl-badge variant="info" icon="comment" class="gl-cursor-pointer">{{
        s__('Observability|Give feedback')
      }}</gl-badge>
    </button>
    <gl-popover
      ref="popover"
      :target="$options.badgeId"
      :title="s__('Observability|Observability feedback')"
      triggers="focus click"
      placement="bottom"
      show-close-button
    >
      {{
        s__(
          'Observability|We would love to learn more about your experience with GitLab Observability.',
        )
      }}
      <gl-link
        target="_blank"
        rel="noopener noreferrer"
        :href="$options.feedbackIssue"
        @click="closeFeedbackPopover"
        >{{ s__('Observability|Give feedback on this experience') }}</gl-link
      >.
    </gl-popover>
  </div>
</template>
