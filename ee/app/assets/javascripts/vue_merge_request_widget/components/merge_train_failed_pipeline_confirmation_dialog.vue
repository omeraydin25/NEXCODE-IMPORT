<script>
import { GlModal, GlButton } from '@gitlab/ui';
import { __ } from '~/locale';

export default {
  name: 'MergeTrainFailedPipelineConfirmationDialog',
  i18n: {
    title: __('Start merge train'),
  },
  components: {
    GlModal,
    GlButton,
  },
  props: {
    visible: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['cancel', 'start-merge-train'],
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
    startMergeTrain() {
      this.$emit('start-merge-train');
      this.hide();
    },
  },
};
</script>
<template>
  <gl-modal
    ref="modal"
    modal-id="merge-train-failed-pipeline-confirmation-dialog"
    size="sm"
    :title="$options.i18n.title"
    :visible="visible"
    @shown="focusCancelButton"
    @hide="$emit('cancel')"
  >
    <p>{{ __('The latest pipeline failed for this merge request.') }}</p>
    <p>{{ __('Do you still want to merge?') }}</p>
    <template #modal-footer>
      <gl-button ref="cancelButton" @click="cancel">{{ __('Cancel') }}</gl-button>
      <gl-button variant="danger" data-testid="start-merge-train" @click="startMergeTrain">
        {{ $options.i18n.title }}
      </gl-button>
    </template>
  </gl-modal>
</template>
