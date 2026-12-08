<script>
import { GlBadge, GlLink } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import timeagoMixin from '~/vue_shared/mixins/timeago';

export default {
  name: 'DastConfigurationHeader',
  components: {
    GlBadge,
    GlLink,
  },
  mixins: [timeagoMixin],
  props: {
    dastEnabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    pipelineId: {
      type: String,
      required: false,
      default: null,
    },
    pipelinePath: {
      type: String,
      required: false,
      default: null,
    },
    pipelineCreatedAt: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    badgeVariant() {
      return this.dastEnabled ? 'success' : 'neutral';
    },
    badgeText() {
      return this.dastEnabled ? s__('DastConfig|Enabled') : s__('DastConfig|Not enabled');
    },
    headerText() {
      return this.showPipelineLink
        ? this.enabledTextWithTime
        : s__('DastConfig|No previous scans found for this project');
    },
    enabledTextWithTime() {
      return sprintf(s__('DastConfig|Last scan triggered %{runTimeAgo} in pipeline '), {
        runTimeAgo: this.timeAgo,
      });
    },
    pipelineIdFormatted() {
      return `#${this.pipelineId}`;
    },
    dastUsedBefore() {
      return Boolean(this.pipelineCreatedAt);
    },
    timeAgo() {
      return this.timeFormatted(this.pipelineCreatedAt);
    },
    showPipelineLink() {
      return this.dastEnabled || this.dastUsedBefore;
    },
  },
};
</script>

<template>
  <div class="gl-border-b gl-border-b-default gl-py-5">
    <gl-badge :variant="badgeVariant">{{ badgeText }}</gl-badge>
    <span class="gl-ml-2">
      <span data-testid="dast-header-text">{{ headerText }}</span>
      <gl-link v-if="showPipelineLink" :href="pipelinePath" data-testid="help-page-link">
        {{ pipelineIdFormatted }}
      </gl-link>
    </span>
  </div>
</template>
