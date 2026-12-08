<script>
import { GlModal, GlSprintf } from '@gitlab/ui';
import { sprintf, s__, __ } from '~/locale';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';

export default {
  name: 'RemoveExclusionConfirmationModal',
  components: {
    GlModal,
    GlSprintf,
  },
  mixins: [glListenersMixin],
  props: {
    visible: {
      type: Boolean,
      required: false,
      default: false,
    },
    name: {
      type: String,
      required: true,
    },
    type: {
      type: String,
      required: true,
    },
  },
  computed: {
    modalTitle() {
      return sprintf(s__('Integrations|Confirm %{type} exclusion removal'), { type: this.type });
    },
  },
  modalOptions: {
    actionPrimary: {
      text: s__('Integrations|Remove exclusion'),
      attributes: { variant: 'danger' },
    },
    actionSecondary: {
      text: __('Cancel'),
      attributes: { category: 'secondary' },
    },
    modalId: 'confirm-remove-exclusion',
  },
};
</script>
<template>
  <gl-modal
    v-bind="$options.modalOptions"
    :title="modalTitle"
    :visible="visible"
    v-on="glListeners()"
  >
    <gl-sprintf
      :message="
        s__(
          'Integrations|You\'re removing an exclusion for %{name}. Are you sure you want to continue?',
        )
      "
    >
      <template #name>
        <strong>{{ name }}</strong>
      </template>
    </gl-sprintf>
  </gl-modal>
</template>
