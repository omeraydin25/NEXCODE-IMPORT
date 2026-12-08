<script>
import { GlModal, GlButton } from '@gitlab/ui';
import runPipelineMixin from '../../mixins/run_pipeline';

export default {
  name: 'MergeFailedPipelineConfirmationDialog',
  components: {
    GlModal,
    GlButton,
  },
  mixins: [runPipelineMixin],
  props: {
    visible: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['cancel', 'merge-with-failed-pipeline'],
  methods: {
    hide() {
      this.$refs.modal.hide();
    },
    cancel() {
      this.hide();
      this.$emit('cancel');
    },
    focusCancelButton() {
      this.$refs.cancelButton.$el.focus();
    },
    mergeChanges() {
      this.$emit('merge-with-failed-pipeline');
      this.hide();
    },
  },
};
</script>
<template>
  <gl-modal
    ref="modal"
    size="sm"
    modal-id="merge-train-failed-pipeline-confirmation-dialog"
    :title="__('Merge unverified changes?')"
    :visible="visible"
    data-testid="merge-failed-pipeline-confirmation-dialog"
    @shown="focusCancelButton"
    @hide="$emit('cancel')"
  >
    <p>
      {{
        __(
          'The merge checks are incomplete because the latest pipeline failed, the pipeline status cannot be verified, or the merge request target branch was changed. You should run a new pipeline before merging.',
        )
      }}
    </p>
    <p>{{ __('Are you sure you want to attempt to merge?') }}</p>
    <template #modal-footer>
      <gl-button ref="cancelButton" data-testid="merge-cancel-btn" @click="cancel">{{
        __('Cancel')
      }}</gl-button>
      <gl-button
        variant="confirm"
        category="secondary"
        data-testid="merge-unverified-changes"
        @click="mergeChanges"
      >
        {{ __('Merge unverified changes') }}
      </gl-button>
      <gl-button
        variant="confirm"
        data-testid="run-pipeline-button"
        :loading="isCreatingPipeline"
        @click="runPipeline"
      >
        {{ __('Run pipeline') }}
      </gl-button>
    </template>
  </gl-modal>
</template>
