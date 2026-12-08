<script>
import { GlModal } from '@gitlab/ui';

import CreateForm from './create_form.vue';

export default {
  name: 'FormModal',
  components: {
    GlModal,
    CreateForm,
  },
  emits: ['change'],
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- show() is part of the component's public API.
    show() {
      this.$refs.modal.show();
    },
    hide() {
      this.$refs.modal.hide();
    },
    onSuccess({ message: successMessage }) {
      this.$emit('change', successMessage);
    },
  },
};
</script>
<template>
  <gl-modal
    ref="modal"
    :title="s__('ComplianceFrameworks|New compliance framework')"
    modal-id="framework-form-modal"
    hide-footer
  >
    <create-form ref="formComponent" @cancel="hide" @success="onSuccess" />
  </gl-modal>
</template>
