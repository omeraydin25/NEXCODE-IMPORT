<script>
import { GlFormGroup, GlFormInput, GlButton } from '@gitlab/ui';
import { mapState, mapActions, mapWritableState } from 'pinia';
import { visitUrl } from '~/lib/utils/url_utility';
import { FORM_VALIDATION_FIELDS } from '../constants';
import { validateTimeout, validateAllowedIp } from '../validations';
import { useGeoSettings } from '../store';

export default {
  name: 'GeoSettingsForm',
  components: {
    GlFormGroup,
    GlFormInput,
    GlButton,
  },
  computed: {
    ...mapState(useGeoSettings, ['formErrors', 'sitesPath', 'formHasError']),
    ...mapWritableState(useGeoSettings, ['timeout', 'allowedIp']),
  },
  methods: {
    ...mapActions(useGeoSettings, ['updateGeoSettings', 'setFormError']),
    redirect() {
      visitUrl(this.sitesPath);
    },
    checkTimeout() {
      this.setFormError({
        key: FORM_VALIDATION_FIELDS.TIMEOUT,
        error: validateTimeout(this.timeout),
      });
    },
    checkAllowedIp() {
      this.setFormError({
        key: FORM_VALIDATION_FIELDS.ALLOWED_IP,
        error: validateAllowedIp(this.allowedIp),
      });
    },
  },
};
</script>

<template>
  <form>
    <gl-form-group
      :label="s__('Geo|Connection timeout')"
      label-for="settings-timeout-field"
      :description="s__('Geo|Time in seconds')"
      :state="Boolean(formErrors.timeout)"
      :invalid-feedback="formErrors.timeout"
    >
      <gl-form-input
        id="settings-timeout-field"
        v-model="timeout"
        class="gl-col-sm-2"
        type="number"
        number
        :class="{ 'is-invalid': Boolean(formErrors.timeout) }"
        @blur="checkTimeout"
      />
    </gl-form-group>
    <gl-form-group
      :label="s__('Geo|Allowed Geo IP')"
      label-for="settings-allowed-ip-field"
      :description="s__(`Geo|Comma-separated, e.g. '1.1.1.1, 2.2.2.0/24'`)"
      :state="Boolean(formErrors.allowedIp)"
      :invalid-feedback="formErrors.allowedIp"
    >
      <gl-form-input
        id="settings-allowed-ip-field"
        v-model="allowedIp"
        class="gl-col-sm-6"
        type="text"
        :class="{ 'is-invalid': Boolean(formErrors.allowedIp) }"
        @blur="checkAllowedIp"
      />
    </gl-form-group>
    <section class="gl-flex">
      <gl-button
        data-testid="settingsSaveButton"
        class="gl-mr-3"
        variant="confirm"
        :disabled="formHasError"
        @click="updateGeoSettings"
        >{{ __('Save changes') }}</gl-button
      >
      <gl-button data-testid="settingsCancelButton" @click="redirect">{{ __('Cancel') }}</gl-button>
    </section>
  </form>
</template>
