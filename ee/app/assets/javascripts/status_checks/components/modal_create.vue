<script>
import { GlButton } from '@gitlab/ui';
import { mapActions } from 'pinia';
import { useStatusChecks } from '../store';
import SharedModal from './shared_modal.vue';

export default {
  name: 'ModalCreate',
  components: {
    GlButton,
    SharedModal,
  },
  methods: {
    ...mapActions(useStatusChecks, ['postStatusCheck']),
    show() {
      this.$refs.modal.show();
    },
  },
  modalId: 'status-checks-create-modal',
};
</script>

<template>
  <div>
    <gl-button category="secondary" size="small" @click="show">
      {{ s__('StatusCheck|Add status check') }}
    </gl-button>
    <shared-modal
      ref="modal"
      :modal-id="$options.modalId"
      :title="s__('StatusCheck|Add status check')"
      :action="postStatusCheck"
    />
  </div>
</template>
