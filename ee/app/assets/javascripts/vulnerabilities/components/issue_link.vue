<script>
import jiraLogo from '@gitlab/svgs/dist/illustrations/logos/jira.svg?url';
import { GlIcon, GlLink, GlTooltipDirective, GlSprintf } from '@gitlab/ui';
import { STATUS_CLOSED } from '~/issues/constants';

export default {
  name: 'IssueLink',
  components: {
    GlIcon,
    GlLink,
    GlSprintf,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  props: {
    issue: {
      type: Object,
      required: true,
    },
    isJira: {
      type: Boolean,
      required: false,
    },
  },
  computed: {
    iconName() {
      return this.issueIsClosed ? 'issue-close' : 'work-item-issue';
    },
    iconVariant() {
      return this.issueIsClosed ? 'current' : 'success';
    },
    issueIsClosed() {
      return this.issue.state === STATUS_CLOSED;
    },
    href() {
      // eslint-disable-next-line local-rules/no-web-url -- Jira issues are external and have no webPath.
      return this.isJira ? this.issue.webUrl : this.issue.webPath;
    },
  },
  jiraLogo,
};
</script>
<template>
  <gl-link
    v-gl-tooltip="issue.title"
    :href="href"
    target="_blank"
    class="gl-inline-flex gl-shrink-0 gl-items-center"
  >
    <span v-if="isJira" class="gl-mr-3 gl-inline-flex gl-min-h-6 gl-items-center">
      <img :src="$options.jiraLogo" :alt="''" class="gl-h-5 gl-w-5" data-testid="jira-logo" />
    </span>
    <gl-icon v-else-if="issueIsClosed" class="gl-mr-2" :name="iconName" :variant="iconVariant" />
    <gl-icon v-else class="gl-mr-2" :name="iconName" :variant="iconVariant" />
    <gl-sprintf v-if="issueIsClosed" :message="__('#%{issueIid} (closed)')">
      <template #issueIid>{{ issue.iid }}</template>
    </gl-sprintf>
    <span v-else>#{{ issue.iid }}</span>
    <gl-icon v-if="isJira" :size="12" name="external-link" class="gl-ml-1" />
  </gl-link>
</template>
