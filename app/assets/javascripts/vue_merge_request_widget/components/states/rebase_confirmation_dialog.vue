<script>
import { GlModal, GlButton } from '@gitlab/ui';

export default {
  name: 'RebaseConfirmationDialog',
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
  emits: ['cancel', 'rebase-confirmed'],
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
    confirmRebase() {
      this.$emit('rebase-confirmed');
      this.hide();
    },
  },
};
</script>

<template>
  <gl-modal
    ref="modal"
    size="sm"
    modal-id="rebase-confirmation-dialog"
    :title="__('Rebase source branch?')"
    :visible="visible"
    data-testid="rebase-confirmation-dialog"
    @shown="focusCancelButton"
    @hide="$emit('cancel')"
  >
    <p>{{ __('This will rebase all commits from the source branch onto the target branch.') }}</p>
    <template #modal-footer>
      <gl-button ref="cancelButton" data-testid="rebase-cancel-btn" @click="cancel">{{
        __('Cancel')
      }}</gl-button>
      <gl-button variant="confirm" data-testid="confirm-rebase" @click="confirmRebase">
        {{ __('Rebase') }}
      </gl-button>
    </template>
  </gl-modal>
</template>
