<script>
import {
  GlForm,
  GlFormInput,
  GlFormInputGroup,
  GlButton,
  GlLoadingIcon,
  GlFormGroup,
} from '@gitlab/ui';
import { __, sprintf } from '~/locale';
import { VALID_CORPUS_MIMETYPE } from '../constants';

export default {
  name: 'CorpusUploadForm',
  components: {
    GlForm,
    GlFormGroup,
    GlFormInput,
    GlLoadingIcon,
    GlFormInputGroup,
    GlButton,
  },
  props: {
    states: {
      type: Object,
      required: true,
    },
  },
  emits: ['begin-file-upload', 'reset-corpus'],
  data() {
    return {
      attachmentName: '',
      corpusName: '',
      files: [],
    };
  },
  computed: {
    hasAttachment() {
      return Boolean(this.attachmentName);
    },
    hasValidName() {
      return !this.nameError;
    },
    hasValidFile() {
      return !this.fileError;
    },
    isShowingUploadText() {
      return this.hasValidFile && !this.isUploaded;
    },
    isShowingAttachmentName() {
      return this.hasAttachment && !this.isUploading;
    },
    isShowingAttachmentCancel() {
      return !this.isUploaded && !this.isUploading;
    },
    isUploading() {
      return this.states?.isUploading;
    },
    isUploaded() {
      return this.progress === 100;
    },
    isUploadButtonEnabled() {
      return !this.corpusName;
    },
    showUploadButton() {
      return this.hasAttachment && !this.isUploading && !this.isUploaded;
    },
    showFilePickerButton() {
      return !this.isUploaded;
    },
    progress() {
      return this.states?.progress;
    },
    progressText() {
      return sprintf(__('Attaching File - %{progress}'), { progress: `${this.progress}%` });
    },
    nameError() {
      return this.states?.errors.name;
    },
    fileError() {
      return this.states?.errors.file;
    },
  },
  beforeUnmount() {
    this.resetAttachment();
    this.cancelUpload();
  },
  methods: {
    clearName() {
      this.corpusName = '';
    },
    resetAttachment() {
      this.$refs.fileUpload.value = null;
      this.attachmentName = '';
      this.files = [];
      this.$emit('reset-corpus');
    },
    cancelUpload() {
      this.$emit('reset-corpus');
    },
    openFileUpload() {
      this.$refs.fileUpload.click();
    },
    beginFileUpload() {
      this.$emit('begin-file-upload', { name: this.corpusName, files: this.files });
    },
    onFileUploadChange(e) {
      this.attachmentName = e.target.files[0].name;
      this.files = e.target.files;
      this.$emit('reset-corpus');
    },
  },
  VALID_CORPUS_MIMETYPE,
};
</script>
<template>
  <gl-form>
    <gl-form-group
      :label="s__('CorpusManagement|Corpus name')"
      label-size="sm"
      label-for="corpus-name"
      :invalid-feedback="nameError"
      :state="hasValidName"
    >
      <gl-form-input-group>
        <gl-form-input
          id="corpus-name"
          ref="input"
          v-model="corpusName"
          data-testid="corpus-name"
          :state="hasValidName"
        />

        <gl-button
          class="gl-absolute gl-right-2 gl-top-2 gl-z-3"
          variant="default"
          category="tertiary"
          size="small"
          name="clear"
          title="title"
          icon="clear"
          :aria-label="__(`Clear`)"
          @click="clearName"
        />
      </gl-form-input-group>
    </gl-form-group>

    <gl-form-group
      :label="s__('CorpusManagement|Corpus file')"
      label-size="sm"
      label-for="corpus-file"
      :invalid-feedback="fileError"
      :state="hasValidFile"
    >
      <gl-button
        v-if="showFilePickerButton"
        data-testid="upload-attachment-button"
        :disabled="isUploading"
        @click="openFileUpload"
      >
        {{ __('Choose File…') }}
      </gl-button>

      <span v-if="isShowingAttachmentName" class="gl-ml-3">
        {{ attachmentName }}
        <gl-button
          v-if="isShowingAttachmentCancel"
          size="small"
          icon="close"
          category="tertiary"
          @click="resetAttachment"
        />
      </span>

      <input
        ref="fileUpload"
        type="file"
        name="corpus_file"
        :accept="$options.VALID_CORPUS_MIMETYPE.mimetype"
        class="gl-hidden"
        @change="onFileUploadChange"
      />
    </gl-form-group>

    <span v-if="isShowingUploadText" class="gl-text-subtle">{{
      s__('CorpusManagement|Corpus files must be in *.zip format. Maximum 5 GB')
    }}</span>

    <gl-form-group>
      <gl-button
        v-if="showUploadButton"
        data-testid="upload-corpus"
        class="gl-mt-2"
        :disabled="isUploadButtonEnabled"
        category="primary"
        variant="confirm"
        @click="beginFileUpload"
      >
        {{ __('Upload file') }}
      </gl-button>
    </gl-form-group>

    <div v-if="isUploading" data-testid="upload-status" class="gl-mt-2">
      <gl-loading-icon inline size="sm" />
      {{ progressText }}
      <gl-button size="small" data-testid="cancel-upload" @click="cancelUpload">
        {{ __('Cancel') }}
      </gl-button>
    </div>
  </gl-form>
</template>
