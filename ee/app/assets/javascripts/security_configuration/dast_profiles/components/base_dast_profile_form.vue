<script>
import { GlAlert, GlButton, GlForm, GlModal } from '@gitlab/ui';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { s__ } from '~/locale';
import dastProfileConfiguratorMixin from 'ee/security_configuration/dast_profiles/dast_profiles_configurator_mixin';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';

export default {
  name: 'BaseDastProfileForm',
  components: {
    GlAlert,
    GlButton,
    GlForm,
    GlModal,
  },
  modal: {
    actionPrimary: {
      text: s__('OnDemandScans|Discard changes'),
      attributes: { variant: 'danger', 'data-testid': 'form-touched-warning' },
    },
    actionCancel: {
      text: s__('OnDemandScans|Keep editing'),
    },
  },
  mixins: [dastProfileConfiguratorMixin(), glSlotsMixin],
  props: {
    mutation: {
      type: Object,
      required: true,
    },
    mutationType: {
      type: String,
      required: true,
    },
    mutationVariables: {
      type: Object,
      required: true,
    },
    showHeader: {
      type: Boolean,
      required: false,
      default: true,
    },
    formTouched: {
      type: Boolean,
      required: false,
      default: false,
    },
    isPolicyProfile: {
      type: Boolean,
      required: false,
      default: false,
    },
    blockSubmit: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['cancel', 'error', 'open-drawer', 'submit', 'success'],
  data() {
    return {
      isLoading: false,
      showAlert: false,
      errors: [],
    };
  },
  watch: {
    formTouched(isTouched) {
      this.setFormTouched({ isTouched });
    },
  },
  methods: {
    onSubmit() {
      this.$emit('submit');

      if (this.blockSubmit) {
        return;
      }

      this.isLoading = true;
      this.hideErrors();

      this.saveProfile();
    },
    saveProfile() {
      this.$apollo
        .mutate({
          mutation: this.mutation,
          variables: { input: this.mutationVariables },
        })
        .then(
          ({
            data: {
              [this.mutationType]: { id, errors = [] },
            },
          }) => {
            if (errors.length > 0) {
              this.showErrors(errors);
              this.isLoading = false;
            } else {
              this.$emit('success', {
                id,
              });
            }
          },
        )
        .catch((exception) => {
          Sentry.captureException(exception);
          this.showErrors();
          this.isLoading = false;
        });
    },
    async onCancelClicked() {
      if (!this.formTouched) {
        this.$emit('cancel');
      } else {
        await this.toggleModal({ showModal: true });
      }
    },
    async discard() {
      await this.discardChanges();
      this.$emit('cancel');
    },
    async keepEditing() {
      await this.toggleModal({ showModal: false });
    },
    showErrors(errors = []) {
      this.errors = errors;
      this.showAlert = true;
    },
    hideErrors() {
      this.errors = [];
      this.showAlert = false;
    },
  },
  modalId: 'discardConfirmationModal',
};
</script>

<template>
  <gl-form novalidate @submit.prevent="onSubmit">
    <h2 v-if="showHeader" class="gl-mb-6" data-testid="header">
      <slot name="title" />
    </h2>

    <gl-alert
      v-if="isPolicyProfile"
      data-testid="dast-policy-profile-alert"
      variant="info"
      class="gl-mb-5"
      :dismissible="false"
    >
      <template v-if="glSlots()['policy-profile-notice']" #default
        ><slot name="policy-profile-notice"
      /></template>
    </gl-alert>

    <gl-alert
      v-if="showAlert"
      variant="danger"
      class="gl-mb-5"
      data-testid="dast-profile-form-alert"
      @dismiss="hideErrors"
    >
      <slot name="error-message" />
      <ul v-if="errors.length" class="gl-mb-0 gl-mt-3">
        <li v-for="error in errors" :key="error" v-text="error"></li>
      </ul>
    </gl-alert>

    <slot />

    <gl-button
      :disabled="isPolicyProfile"
      :loading="isLoading"
      type="submit"
      variant="confirm"
      class="js-no-auto-disable"
      data-testid="dast-profile-form-submit-button"
    >
      {{ s__('DastProfiles|Save profile') }}
    </gl-button>
    <gl-button
      class="gl-ml-2"
      data-testid="dast-profile-form-cancel-button"
      @click="onCancelClicked"
    >
      {{ __('Cancel') }}
    </gl-button>

    <gl-modal
      :ref="$options.modalId"
      size="sm"
      :modal-id="$options.modalId"
      :visible="sharedData.showDiscardChangesModal"
      :title="s__('OnDemandScans|You have unsaved changes')"
      :action-primary="$options.modal.actionPrimary"
      :action-cancel="$options.modal.actionCancel"
      ok-variant="danger"
      data-testid="dast-profile-form-cancel-modal"
      @change="keepEditing"
      @canceled="keepEditing"
      @primary="discard"
    >
      {{
        s__(
          'OnDemandScans|Do you want to discard the changes or keep editing this profile? Unsaved changes will be lost.',
        )
      }}
    </gl-modal>
  </gl-form>
</template>
