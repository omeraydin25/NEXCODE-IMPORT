<script>
import { createOfflineImport } from '~/api/offline_transfer_api';
import {
  HTTP_STATUS_TOO_MANY_REQUESTS,
  HTTP_STATUS_UNPROCESSABLE_ENTITY,
} from '~/lib/utils/http_status';
import { s__ } from '~/locale';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import FormStepper from '~/import/offline_transfer/components/form_stepper.vue';
import ImportConfigTab from '~/import/offline_transfer/import/import_config_tab.vue';
import ReviewImportTab from '~/import/offline_transfer/import/review_import_tab.vue';
import SelectDestinationTab from '~/import/offline_transfer/import/select_destination_tab.vue';
import {
  OFFLINE_IMPORT_TAB_HEADINGS,
  DESTINATION_TOP_LEVEL,
  DESTINATION_EXISTING_GROUP,
} from '../constants';
import { isImportStorageConfigValid } from '../storage_config_validation';
import { extractServerMessage } from '../utils';

export default {
  name: 'OfflineTransferImportApp',
  components: {
    FormStepper,
    ImportConfigTab,
    ReviewImportTab,
    SelectDestinationTab,
  },
  data() {
    return {
      destinationConfig: {
        type: DESTINATION_TOP_LEVEL,
        parentGroup: null,
      },
      showDestinationConfigTabError: false,
      storageConfig: {
        accessKeyId: '',
        secretAccessKey: '',
        region: '',
        bucketName: '',
        pathStyle: false,
        exportPrefix: '',
      },
      showStorageConfigTabError: false,
      hasSubmitSucceeded: false,
      submissionError: '',
      isSubmitting: false,
      isRetryBlocked: false,
    };
  },
  computed: {
    isDestinationValid() {
      return (
        this.destinationConfig.type === DESTINATION_TOP_LEVEL ||
        Boolean(this.destinationConfig.parentGroup)
      );
    },
    destinationNamespace() {
      return this.destinationConfig.type === DESTINATION_EXISTING_GROUP
        ? this.destinationConfig.parentGroup.fullPath
        : '';
    },
    importPayload() {
      return {
        bucket: this.storageConfig.bucketName.trim(),
        export_prefix: this.storageConfig.exportPrefix.trim(),
        aws_s3_configuration: {
          aws_access_key_id: this.storageConfig.accessKeyId.trim(),
          aws_secret_access_key: this.storageConfig.secretAccessKey.trim(),
          region: this.storageConfig.region.trim(),
          path_style: this.storageConfig.pathStyle,
        },
        import_all: { destination_namespace: this.destinationNamespace },
      };
    },
  },
  methods: {
    validateStep(stepIndex) {
      switch (stepIndex) {
        case 0:
          return this.isDestinationValid;
        case 1:
          return isImportStorageConfigValid(this.storageConfig);
        case 2:
          return true;
        default:
          return false;
      }
    },
    onValidationFailed(stepIndex) {
      if (stepIndex === 0) {
        this.showDestinationConfigTabError = true;
      } else if (stepIndex === 1) {
        this.showStorageConfigTabError = true;
      }
    },
    onStepChanged({ previousTabIndex }) {
      if (previousTabIndex === 0) {
        this.showDestinationConfigTabError = false;
      } else if (previousTabIndex === 1) {
        this.showStorageConfigTabError = false;
      } else if (previousTabIndex === 2) {
        this.submissionError = '';
        this.isRetryBlocked = false;
      }
    },
    async submitForm() {
      this.isSubmitting = true;
      this.submissionError = '';

      try {
        await createOfflineImport(this.importPayload);
        this.hasSubmitSucceeded = true;
      } catch (error) {
        const status = error.response?.status;
        const serverMessage = extractServerMessage(error);

        const isUserActionableError =
          (status === HTTP_STATUS_UNPROCESSABLE_ENTITY ||
            status === HTTP_STATUS_TOO_MANY_REQUESTS) &&
          Boolean(serverMessage);

        if (isUserActionableError) {
          this.submissionError = serverMessage;
          // block retry until user steps back
          this.isRetryBlocked = true;
        } else {
          this.submissionError = s__(
            'OfflineTransferImport|Something went wrong. Try again later.',
          );
          captureException(error);
        }
      } finally {
        this.isSubmitting = false;
      }
    },
  },
  STEPS: OFFLINE_IMPORT_TAB_HEADINGS,
};
</script>

<template>
  <div>
    <header class="gl-my-5">
      <h1 class="gl-heading-display">
        {{ s__('OfflineTransferImport|Import for offline transfer') }}
      </h1>
      <p class="gl-max-w-2xl" data-testid="offline-import-subheading">
        {{
          s__(
            'OfflineTransferImport|Import your exported groups from an AWS S3 storage service you control. Each group is imported with all of its subgroups and projects.',
          )
        }}
      </p>
    </header>

    <form-stepper
      :steps="$options.STEPS"
      :validate-step="validateStep"
      :completion-button-text="s__('OfflineTransferImport|Start import')"
      :is-form-complete="hasSubmitSucceeded"
      :is-submitting="isSubmitting"
      :is-completion-disabled="isRetryBlocked"
      @complete="submitForm"
      @validation-failed="onValidationFailed"
      @stepped-back="onStepChanged"
      @stepped-forward="onStepChanged"
    >
      <template #step-0>
        <select-destination-tab
          :destination-selection="destinationConfig"
          :validation-attempted="showDestinationConfigTabError"
          @destination-input="destinationConfig = $event"
        />
      </template>
      <template #step-1>
        <import-config-tab
          :storage-config="storageConfig"
          :validation-attempted="showStorageConfigTabError"
          @storage-input="storageConfig = $event"
        />
      </template>
      <template #step-2>
        <h2 v-if="!hasSubmitSucceeded" class="gl-heading-3">
          {{ s__('OfflineTransferImport|Review and import') }}
        </h2>
        <review-import-tab
          :destination-config="destinationConfig"
          :storage-config="storageConfig"
          :has-submit-succeeded="hasSubmitSucceeded"
          :submission-error="submissionError"
        />
      </template>
    </form-stepper>
  </div>
</template>
