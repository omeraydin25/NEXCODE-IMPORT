<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { __, s__ } from '~/locale';
import { forwardDeploymentFailureModalId, PASSED_STATUS } from '~/ci/constants';
import { getRetryButtonVariant } from '../../utils';
import JobSidebarRetryButton from './job_sidebar_retry_button.vue';

export default {
  name: 'SidebarHeader',
  i18n: {
    cancelJobButtonLabel: s__('Job|Cancel'),
    debug: __('Debug'),
    eraseLogButtonLabel: s__('Job|Erase job log and artifacts'),
    forceCancelJobButtonLabel: s__('Job|Force cancel'),
  },
  forwardDeploymentFailureModalId,
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  components: {
    GlButton,
    JobSidebarRetryButton,
  },
  props: {
    restJob: {
      type: Object,
      required: true,
    },
    manualJob: {
      type: Boolean,
      required: false,
      default: false,
    },
    inputsSpec: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  emits: ['update-variables'],
  computed: {
    buttonTitle() {
      return this.restJob.status?.text === PASSED_STATUS ? s__('Job|Run again') : s__('Job|Retry');
    },
    jobConfirmationMessage() {
      return this.restJob.status.action.confirmation_message;
    },
    isManualJob() {
      return Boolean(this.manualJob);
    },
    hasInputs() {
      return this.inputsSpec?.length > 0;
    },
    retryButtonVariant() {
      return getRetryButtonVariant(this.restJob);
    },
    jobHasPath() {
      return Boolean(
        this.restJob.erase_path ||
        this.restJob.terminal_path ||
        this.restJob.retry_path ||
        this.restJob.cancel_path ||
        this.restJob.force_cancel_path,
      );
    },
  },
};
</script>

<template>
  <div v-if="jobHasPath" class="gl-flex gl-gap-3">
    <job-sidebar-retry-button
      v-if="restJob.retry_path"
      v-gl-tooltip.bottom
      :retry-button-title="buttonTitle"
      :is-manual-job="isManualJob"
      :has-inputs="hasInputs"
      :href="restJob.retry_path"
      :confirmation-message="jobConfirmationMessage"
      :job-name="restJob.name"
      :modal-id="$options.forwardDeploymentFailureModalId"
      :variant="retryButtonVariant"
      data-testid="retry-button"
      @update-variables-clicked="$emit('update-variables')"
    />
    <gl-button
      v-if="restJob.cancel_path"
      v-gl-tooltip.bottom
      :title="$options.i18n.cancelJobButtonLabel"
      :aria-label="$options.i18n.cancelJobButtonLabel"
      :href="restJob.cancel_path"
      variant="danger"
      size="small"
      data-method="post"
      data-testid="cancel-button"
      rel="nofollow"
    >
      {{ $options.i18n.cancelJobButtonLabel }}
    </gl-button>
    <gl-button
      v-if="restJob.force_cancel_path"
      v-gl-tooltip.bottom
      :title="s__('Job|Force cancel a job stuck in canceling state')"
      :aria-label="$options.i18n.forceCancelJobButtonLabel"
      :href="restJob.force_cancel_path"
      :data-confirm="
        s__(
          'Job|Are you sure you want to force cancel this job? This will immediately mark the job as canceled, even if the job is still running.',
        )
      "
      data-confirm-btn-variant="danger"
      variant="danger"
      size="small"
      data-method="post"
      data-testid="force-cancel-button"
      rel="nofollow"
    >
      {{ $options.i18n.forceCancelJobButtonLabel }}
    </gl-button>
    <gl-button
      v-if="restJob.erase_path"
      v-gl-tooltip.bottom
      :title="$options.i18n.eraseLogButtonLabel"
      :aria-label="$options.i18n.eraseLogButtonLabel"
      :href="restJob.erase_path"
      :data-confirm="s__('Job|Are you sure you want to erase this job log and artifacts?')"
      data-testid="job-log-erase-link"
      data-confirm-btn-variant="danger"
      data-method="post"
      icon="remove"
      category="tertiary"
      size="small"
      class="btn-icon gl-self-center"
    />
    <gl-button
      v-if="restJob.terminal_path"
      v-gl-tooltip.bottom
      :href="restJob.terminal_path"
      :title="$options.i18n.debug"
      :aria-label="$options.i18n.debug"
      target="_blank"
      icon="external-link"
      category="tertiary"
      size="small"
      class="btn-icon gl-self-center"
      data-testid="terminal-link"
    />
  </div>
</template>
