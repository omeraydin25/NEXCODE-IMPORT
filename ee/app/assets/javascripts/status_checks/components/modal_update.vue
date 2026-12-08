<script>
import { mapActions } from 'pinia';
import { useStatusChecks } from '../store';
import SharedModal from './shared_modal.vue';

export default {
  name: 'ModalUpdate',
  components: {
    SharedModal,
  },
  props: {
    statusCheck: {
      type: Object,
      required: true,
    },
  },
  methods: {
    ...mapActions(useStatusChecks, ['putStatusCheck']),
    // eslint-disable-next-line vue/no-unused-properties -- show() is part of the component's public API.
    show() {
      this.$refs.modal.show();
    },
  },
  modalId: 'status-checks-update-modal',
};
</script>

<template>
  <shared-modal
    ref="modal"
    :modal-id="$options.modalId"
    :title="s__('StatusCheck|Update status check')"
    :status-check="statusCheck"
    :action="putStatusCheck"
  />
</template>
