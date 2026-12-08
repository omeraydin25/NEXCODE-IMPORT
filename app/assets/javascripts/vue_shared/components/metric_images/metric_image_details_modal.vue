<script>
import { GlButton, GlForm, GlFormGroup, GlFormInput, GlModal } from '@gitlab/ui';
import { mapState, mapActions } from 'pinia';
import { s__, sprintf } from '~/locale';
import { isValidURL } from '~/lib/utils/url_utility';
import { useMetricImages } from '~/vue_shared/components/metric_images/store';

export default {
  name: 'MetricImageDetailsModal',
  components: {
    GlButton,
    GlForm,
    GlFormGroup,
    GlFormInput,
    GlModal,
  },
  props: {
    edit: {
      type: Boolean,
      required: false,
      default: false,
    },
    imageFiles: {
      type: [Array, FileList],
      required: false,
      default: () => [],
    },
    imageId: {
      type: Number,
      required: false,
      default: null,
    },
    filename: {
      type: String,
      required: false,
      default: '',
    },
    visible: {
      type: Boolean,
      required: true,
    },
    url: {
      type: String,
      required: false,
      default: '',
    },
    urlText: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['hidden'],
  data() {
    return {
      modalUrl: this.url,
      modalUrlText: this.urlText,
    };
  },
  computed: {
    ...mapState(useMetricImages, ['isUploadingImage']),
    title() {
      return this.edit
        ? sprintf(s__('Incident|Editing %{filename}'), { filename: this.filename })
        : s__('Incidents|Add image details');
    },
    isUrlValid() {
      return this.modalUrl === '' || isValidURL(this.modalUrl);
    },
  },
  methods: {
    ...mapActions(useMetricImages, ['uploadImage', 'updateImage']),
    clear() {
      this.modalUrl = this.url;
      this.modalUrlText = this.urlText;
      this.$emit('hidden');
    },
    async submit() {
      if (!this.isUrlValid) {
        this.$refs.urlInput.$el.focus();
        return;
      }

      if (this.edit) {
        await this.updateImage({
          imageId: this.imageId,
          url: this.modalUrl,
          urlText: this.modalUrlText,
        });
        this.clear();

        return;
      }

      await this.uploadImage({
        files: this.imageFiles,
        url: this.modalUrl,
        urlText: this.modalUrlText,
      });
      this.clear();
    },
  },
};
</script>

<template>
  <gl-modal
    modal-id="metric-image-details-modal"
    size="sm"
    :title="title"
    :visible="visible"
    @hidden="clear"
  >
    <p v-if="!edit" data-testid="metric-image-details-modal-description">
      {{
        s__(
          "Incidents|Add text or a link to display with your image. If you don't add either, the file name displays instead.",
        )
      }}
    </p>

    <gl-form
      id="metric-image-details-modal-form"
      data-testid="metric-image-details-modal-form"
      @submit.prevent="submit"
    >
      <gl-form-group
        :label="__('Text (optional)')"
        label-for="metric-image-details-modal-text-input"
      >
        <gl-form-input
          id="metric-image-details-modal-text-input"
          v-model="modalUrlText"
          data-testid="metric-image-details-modal-text-input"
        />
      </gl-form-group>

      <gl-form-group
        data-testid="metric-image-details-url-form-group"
        :label="__('Link (optional)')"
        label-for="metric-image-details-modal-url-input"
        :description="s__('Incidents|Must start with http:// or https://')"
        :invalid-feedback="__('Invalid URL')"
        :state="isUrlValid"
      >
        <gl-form-input
          id="metric-image-details-modal-url-input"
          ref="urlInput"
          v-model="modalUrl"
          data-testid="metric-image-details-modal-url-input"
          :state="isUrlValid"
          lazy
        />
      </gl-form-group>
    </gl-form>

    <template #modal-footer>
      <gl-button category="primary" variant="default" @click="clear">
        {{ __('Cancel') }}
      </gl-button>

      <gl-button
        form="metric-image-details-modal-form"
        :loading="isUploadingImage"
        category="primary"
        variant="confirm"
        type="submit"
      >
        {{ edit ? __('Update') : __('Upload') }}
      </gl-button>
    </template>
  </gl-modal>
</template>
