<script>
import { GlButton } from '@gitlab/ui';
import { s__ } from '~/locale';
import { PRE_SCAN_VERIFICATION_STATUS } from '../constants';
import PreScanVerificationIcon from './pre_scan_verification_icon.vue';
import PipelineDetails from './pipeline_details.vue';

export default {
  name: 'PreScanVerificationStatus',
  components: {
    GlButton,
    PreScanVerificationIcon,
    PipelineDetails,
  },
  props: {
    status: {
      type: String,
      required: false,
      default: PRE_SCAN_VERIFICATION_STATUS.DEFAULT,
    },
    pipelineId: {
      type: String,
      required: false,
      default: '',
    },
    pipelineCreatedAt: {
      type: String,
      required: false,
      default: '',
    },
    pipelinePath: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['select-results'],
  computed: {
    isDefaultStatus() {
      return this.status === PRE_SCAN_VERIFICATION_STATUS.DEFAULT;
    },
    verificationButtonText() {
      return this.isDefaultStatus
        ? s__('PreScanVerification|Verify configuration')
        : s__('PreScanVerification|View results');
    },
  },
};
</script>

<template>
  <div
    class="gl-border gl-flex gl-w-full gl-items-center gl-gap-3 gl-rounded-base gl-bg-subtle gl-p-5"
  >
    <pre-scan-verification-icon :status="status" />

    <div class="gl-grow">
      <h3 class="gl-m-0 gl-mb-1 gl-text-lg">
        {{ s__('PreScanVerification|Pre-scan verification') }}
        <span class="gl-ml-1 gl-text-base gl-font-normal gl-text-subtle">
          {{ s__('PreScanVerification|(optional)') }}
        </span>
      </h3>
      <div data-testid="status-message">
        <span v-if="isDefaultStatus" class="gl-text-subtle">{{
          s__(
            'PreScanVerification|Test your configuration and identify potential errors before running a full scan.',
          )
        }}</span>
        <pipeline-details
          v-else
          class="gl-text-subtle"
          :status="status"
          :pipeline-id="pipelineId"
          :pipeline-path="pipelinePath"
          :pipeline-created-at="pipelineCreatedAt"
        />
      </div>
    </div>

    <div class="gl-self-center">
      <gl-button
        data-testid="pre-scan-results-btn"
        variant="default"
        category="primary"
        @click="$emit('select-results')"
        >{{ verificationButtonText }}</gl-button
      >
    </div>
  </div>
</template>
