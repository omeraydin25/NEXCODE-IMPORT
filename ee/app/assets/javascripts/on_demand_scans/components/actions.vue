<script>
import { GlButton } from '@gitlab/ui';
import pipelineCancelMutation from '~/ci/pipeline_details/graphql/mutations/cancel_pipeline.mutation.graphql';
import pipelineRetryMutation from '~/ci/pipeline_details/graphql/mutations/retry_pipeline.mutation.graphql';
import { s__ } from '~/locale';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { securityProjectPipelinePath } from 'ee/lib/utils/path_helpers/pipelines';
import {
  PIPELINES_GROUP_RUNNING,
  PIPELINES_GROUP_PENDING,
  PIPELINES_GROUP_SUCCESS_WITH_WARNINGS,
  PIPELINES_GROUP_FAILED,
  PIPELINES_GROUP_SUCCESS,
} from '../constants';
import ActionButton from './action_button.vue';

const CANCELLING_PROPERTY = 'isCancelling';
const RETRYING_PROPERTY = 'isRetrying';

export const cancelError = s__('OnDemandScans|The scan could not be canceled.');
export const retryError = s__('OnDemandScans|The scan could not be retried.');

export default {
  name: 'OnDemandScansActions',
  components: {
    GlButton,
    ActionButton,
  },
  inject: ['projectPath'],
  props: {
    scan: {
      type: Object,
      required: true,
    },
  },
  emits: ['action', 'error'],
  data() {
    return {
      [CANCELLING_PROPERTY]: false,
      [RETRYING_PROPERTY]: false,
    };
  },
  computed: {
    isCancellable() {
      return [PIPELINES_GROUP_RUNNING, PIPELINES_GROUP_PENDING].includes(
        this.scan?.detailedStatus?.group,
      );
    },
    isRetryable() {
      return [PIPELINES_GROUP_SUCCESS_WITH_WARNINGS, PIPELINES_GROUP_FAILED].includes(
        this.scan?.detailedStatus?.group,
      );
    },
    isEditable() {
      return Boolean(this.scan.editPath);
    },
    hasResults() {
      return this.isRetryable || this.scan?.detailedStatus?.group === PIPELINES_GROUP_SUCCESS;
    },
    viewResultsPath() {
      return this.hasResults
        ? securityProjectPipelinePath(this.projectPath, getIdFromGraphQLId(this.scan.id))
        : '';
    },
  },
  watch: {
    'scan.detailedStatus.group': function detailedStatusGroupWatcher() {
      this[CANCELLING_PROPERTY] = false;
      this[RETRYING_PROPERTY] = false;
    },
  },
  methods: {
    action({ loadingProperty, mutation, mutationType, defaultErrorMessage }) {
      this.$emit('action');
      this[loadingProperty] = true;
      this.$apollo
        .mutate({
          mutation,
          variables: {
            id: this.scan.id,
          },
          context: {
            featureCategory: 'continuous_integration',
          },
          update: (_store, { data = {} }) => {
            const [errorMessage] = data[mutationType]?.errors ?? [];

            if (errorMessage) {
              this.triggerError(loadingProperty, errorMessage);
            }
          },
        })
        .catch((exception) => {
          this.triggerError(loadingProperty, defaultErrorMessage, exception);
        });
    },
    cancelPipeline() {
      this.action({
        loadingProperty: CANCELLING_PROPERTY,
        mutation: pipelineCancelMutation,
        mutationType: 'pipelineCancel',
        defaultErrorMessage: this.$options.i18n.cancelError,
      });
    },
    retryPipeline() {
      this.action({
        loadingProperty: RETRYING_PROPERTY,
        mutation: pipelineRetryMutation,
        mutationType: 'pipelineRetry',
        defaultErrorMessage: this.$options.i18n.retryError,
      });
    },
    triggerError(loadingProperty, message, exception) {
      this[loadingProperty] = false;
      this.$emit('error', message, exception);
    },
  },
  i18n: {
    cancelError,
    retryError,
  },
};
</script>

<template>
  <div class="gl-flex gl-justify-end">
    <gl-button
      v-if="hasResults"
      data-testid="view-scan-results-button"
      size="small"
      :href="viewResultsPath"
    >
      {{ s__('OnDemandScans|View results') }}
    </gl-button>
    <action-button
      v-if="isCancellable"
      data-testid="cancel-scan-button"
      action-type="cancel"
      :label="__('Cancel')"
      :is-loading="isCancelling"
      @click="cancelPipeline"
    />
    <action-button
      v-if="isRetryable"
      class="gl-ml-3"
      data-testid="retry-scan-button"
      action-type="retry"
      :label="__('Retry')"
      :is-loading="isRetrying"
      @click="retryPipeline"
    />
    <action-button
      v-if="isEditable"
      data-testid="edit-scan-button"
      action-type="pencil"
      :label="__('Edit')"
      :href="scan.editPath"
    />
  </div>
</template>
