<script>
import { mapState } from 'pinia';
import { sprintf, s__ } from '~/locale';
import { useIntegrationForm } from '../../store';
import UploadDropzoneField from '../upload_dropzone_field.vue';
import Connection from './connection.vue';

export default {
  name: 'IntegrationSectionGooglePlay',
  components: {
    Connection,
    UploadDropzoneField,
  },
  data() {
    return {
      dropzoneAllowList: ['.json'],
    };
  },
  computed: {
    ...mapState(useIntegrationForm, ['propsSource']),
    dynamicFields() {
      return this.propsSource.fields.filter(
        (field) => field.name !== 'service_account_key_file_name',
      );
    },
    fileNameField() {
      return this.propsSource.fields.find(
        (field) => field.name === 'service_account_key_file_name',
      );
    },
    dropzoneLabel() {
      return this.fileNameField.value
        ? sprintf(s__('GooglePlay|Upload a new service account key (replace %{currentFileName})'), {
            currentFileName: this.fileNameField.value,
          })
        : s__('GooglePlay|Service account key (.JSON)');
    },
    dropzoneHelpText() {
      return this.fileNameField.value
        ? s__('GooglePlay|Leave empty to use your current service account key.')
        : '';
    },
  },
};
</script>

<template>
  <span>
    <connection :fields="dynamicFields" />

    <upload-dropzone-field
      name="service[service_account_key]"
      :label="dropzoneLabel"
      :help-text="dropzoneHelpText"
      file-input-name="service[service_account_key_file_name]"
      :allow-list="dropzoneAllowList"
      :description="
        s__('GooglePlay|Drag your key file here or %{linkStart}click to upload%{linkEnd}.')
      "
      :error-message="
        s__('GooglePlay|Error: The file you\'re trying to upload is not a service account key.')
      "
      :confirm-message="s__('GooglePlay|Drag your key file to start the upload.')"
    />
  </span>
</template>
