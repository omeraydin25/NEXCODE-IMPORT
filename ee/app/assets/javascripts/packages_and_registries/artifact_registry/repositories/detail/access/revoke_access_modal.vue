<script>
import { GlAlert, GlModal } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { __ } from '~/locale';

export default {
  name: 'ArtifactRegistryRevokeAccessModal',
  components: {
    GlAlert,
    GlModal,
  },
  model: {
    prop: 'visible',
    event: 'change',
  },
  props: {
    visible: {
      type: Boolean,
      required: true,
    },
    title: {
      type: String,
      required: true,
    },
    actionText: {
      type: String,
      required: true,
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    returnFocus: {
      type: String,
      required: false,
      default: null,
    },
    errors: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  emits: ['change', 'confirm', 'hidden'],
  data() {
    return {
      modalId: uniqueId('revoke-access-modal-'),
    };
  },
  computed: {
    primaryAction() {
      return {
        text: this.actionText,
        attributes: { variant: 'danger', loading: this.loading },
      };
    },
  },
  methods: {
    onPrimary(event) {
      event.preventDefault();
      this.$emit('confirm');
    },
    onHide(event) {
      if (this.loading) event.preventDefault();
    },
  },
  cancelAction: { text: __('Cancel') },
};
</script>

<template>
  <gl-modal
    :return-focus="returnFocus"
    :modal-id="modalId"
    :visible="visible"
    :title="title"
    :action-primary="primaryAction"
    :action-cancel="$options.cancelAction"
    size="md"
    no-close-on-backdrop
    data-testid="revoke-access-modal"
    @primary="onPrimary"
    @change="$emit('change', $event)"
    @hide="onHide"
    @hidden="$emit('hidden')"
  >
    <gl-alert
      v-if="errors.length"
      variant="danger"
      :dismissible="false"
      class="gl-mb-5"
      data-testid="revoke-access-errors"
    >
      <ul v-if="errors.length > 1" class="gl-mb-0 gl-pl-5">
        <li v-for="(line, index) in errors" :key="index">{{ line }}</li>
      </ul>
      <template v-else>{{ errors[0] }}</template>
    </gl-alert>

    <slot />
  </gl-modal>
</template>
