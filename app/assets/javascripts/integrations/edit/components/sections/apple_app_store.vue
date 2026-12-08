<script>
import { mapState } from 'pinia';
import { sprintf, s__ } from '~/locale';
import { useIntegrationForm } from '../../store';
import UploadDropzoneField from '../upload_dropzone_field.vue';
import Connection from './connection.vue';

export default {
  name: 'IntegrationSectionAppleAppStore',
  components: {
    Connection,
    UploadDropzoneField,
  },
  data() {
    return {
      dropzoneAllowList: ['.p8'],
    };
  },
  computed: {
    ...mapState(useIntegrationForm, ['propsSource']),
    dynamicFields() {
      return this.propsSource.fields.filter(
        (field) => field.name !== 'app_store_private_key_file_name',
      );
    },
    fileNameField() {
      return this.propsSource.fields.find(
        (field) => field.name === 'app_store_private_key_file_name',
      );
    },
    dropzoneLabel() {
      return this.fileNameField.value
        ? sprintf(
            s__(
              'AppleAppStore|Upload a new Apple App Store Connect Private Key (replace %{currentFileName})',
            ),
            {
              currentFileName: this.fileNameField.value,
            },
          )
        : s__('AppleAppStore|The Apple App Store Connect Private Key (.p8)');
    },
    dropzoneHelpText() {
      return this.fileNameField.value
        ? s__('AppleAppStore|Leave empty to use your current Private Key.')
        : '';
    },
  },
};
</script>

<template>
  <span>
    <connection :fields="dynamicFields" />

    <upload-dropzone-field
      name="service[app_store_private_key]"
      :label="dropzoneLabel"
      :help-text="dropzoneHelpText"
      file-input-name="service[app_store_private_key_file_name]"
      :allow-list="dropzoneAllowList"
      :description="
        s__(
          'AppleAppStore|Drag your Private Key file here or %{linkStart}click to upload%{linkEnd}.',
        )
      "
      :error-message="
        s__(
          'AppleAppStore|Error: You are trying to upload something other than a Private Key file.',
        )
      "
      :confirm-message="s__('AppleAppStore|Drop your Private Key file to start the upload.')"
    />
  </span>
</template>
