<script>
import { GlAlert, GlButton, GlForm, GlFormGroup, GlFormInput } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import { visitUrl } from '~/lib/utils/url_utility';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { semverRegex } from '~/lib/utils/regexp';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import MarkdownEditor from '~/vue_shared/components/markdown/markdown_editor.vue';
import { helpPagePath } from '~/helpers/help_page_helper';
import createModelVersionMutation from '~/ml/experiment_tracking/graphql/mutations/promote_model_version.mutation.graphql';
import ModelSelectionDropdown from './model_selection_dropdown.vue';

export default {
  name: 'PromoteRun',
  components: {
    PageHeading,
    GlAlert,
    GlButton,
    GlForm,
    GlFormGroup,
    GlFormInput,
    MarkdownEditor,
    ModelSelectionDropdown,
  },
  props: {
    candidate: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      version: null,
      description: '',
      errorMessage: null,
      versionData: null,
      markdownDocPath: helpPagePath('user/markdown'),
      markdownEditorRestrictedToolBarItems: ['full-screen'],
      selectedModel: null,
    };
  },
  computed: {
    versionDescription() {
      if (this.latestVersion) {
        return sprintf(
          s__(
            'MlExperimentTracking|Must be a semantic version. Latest version is %{latestVersion}',
          ),
          {
            latestVersion: this.latestVersion,
          },
        );
      }
      return s__('MlExperimentTracking|Must be a semantic version.');
    },
    autocompleteDataSources() {
      return gl.GfmAutoComplete?.dataSources;
    },
    isSemver() {
      return semverRegex.test(this.version);
    },
    invalidFeedback() {
      if (this.version === null) {
        return this.versionDescription;
      }
      if (!this.isSemver) {
        return s__('MlExperimentTracking|Version is not a valid semantic version.');
      }
      return null;
    },
    modelGid() {
      return this.candidate?.modelGid || this.selectedModel?.id;
    },
    submitDisabled() {
      return this.version === null || !this.isSemver || this.modelGid === null;
    },
    latestVersion() {
      return this.candidate?.latestVersion || this.selectedModel?.latestVersion?.version;
    },
  },
  methods: {
    async createModelVersion() {
      const { data } = await this.$apollo.mutate({
        mutation: createModelVersionMutation,
        variables: {
          projectPath: this.candidate.projectPath,
          modelId: this.modelGid,
          version: this.version,
          description: this.description,
          candidateId: this.candidate.info.gid,
        },
      });

      return data;
    },
    async create() {
      try {
        if (!this.versionData) {
          this.versionData = await this.createModelVersion();
        }
        const errors = this.versionData?.mlModelVersionCreate?.errors || [];

        if (errors.length) {
          this.errorMessage = errors.join(', ');
          this.versionData = null;
        } else {
          const { showPath } = this.versionData.mlModelVersionCreate.modelVersion._links;
          visitUrl(showPath);
        }
      } catch (error) {
        Sentry.captureException(error);
        this.errorMessage = error;
      }
    },
    cancel() {
      visitUrl(this.modelPath);
    },
    hideAlert() {
      this.errorMessage = null;
    },
    setDescription(newText) {
      if (!this.isSubmitting) {
        this.description = newText;
      }
    },
  },
  descriptionFormFieldProps: {
    placeholder: s__('MlExperimentTracking|Enter a model version description'),
    id: 'model-version-description',
    name: 'model-version-description',
  },
};
</script>

<template>
  <div>
    <gl-alert
      v-if="errorMessage"
      class="gl-mt-5"
      data-testid="create-alert"
      variant="danger"
      @dismiss="hideAlert"
      >{{ errorMessage }}
    </gl-alert>

    <page-heading :heading="s__('MlExperimentTracking|Promote run')">
      <template #description>
        {{ s__('MlExperimentTracking|Complete the form below to promote run to a model version.') }}
      </template>
    </page-heading>

    <gl-form>
      <gl-form-group
        data-testid="modelSelectionDescriptionId"
        :label="s__('MlExperimentTracking|Model')"
        state
        :description="
          s__(
            'MlExperimentTracking|Select the model that will contain the new version. The run will move to the default experiment of that model.',
          )
        "
      >
        <p v-if="candidate.modelGid">
          {{ candidate.modelName }}
        </p>
        <model-selection-dropdown
          v-else
          v-model="selectedModel"
          :project-path="candidate.projectPath"
        />
      </gl-form-group>
      <gl-form-group
        data-testid="versionDescriptionId"
        :label="s__('MlExperimentTracking|Version')"
        label-for="versionId"
        :state="isSemver"
        :invalid-feedback="!version ? '' : invalidFeedback"
        :valid-feedback="
          isSemver ? s__('MlExperimentTracking|Version is valid semantic version.') : ''
        "
        :description="versionDescription"
      >
        <gl-form-input
          id="versionId"
          v-model="version"
          data-testid="versionId"
          type="text"
          required
          :placeholder="s__('MlExperimentTracking|For example 1.0.0')"
          autocomplete="off"
        />
      </gl-form-group>
      <gl-form-group
        :label="s__('MlExperimentTracking|Description')"
        label-for="descriptionId"
        class="common-note-form gfm-form js-main-target-form new-note gl-grow"
        optional
        :optional-text="s__('MlExperimentTracking|(Optional)')"
      >
        <markdown-editor
          ref="markdownEditor"
          data-testid="descriptionId"
          :value="description"
          enable-autocomplete
          :autocomplete-data-sources="autocompleteDataSources"
          :enable-content-editor="true"
          :form-field-props="$options.descriptionFormFieldProps"
          :render-markdown-path="candidate.markdownPreviewPath"
          :markdown-docs-path="markdownDocPath"
          :disable-attachments="false"
          :placeholder="s__('MlExperimentTracking|Enter some description')"
          :restricted-tool-bar-items="markdownEditorRestrictedToolBarItems"
          @input="setDescription"
        />
      </gl-form-group>
      <div class="gl-flex gl-gap-3">
        <gl-button
          :disabled="submitDisabled"
          data-testid="primary-button"
          variant="confirm"
          @click="create"
          >{{ s__('MlExperimentTracking|Promote') }}
        </gl-button>
        <gl-button data-testid="secondary-button" variant="default" @click="cancel"
          >{{ __('Cancel') }}
        </gl-button>
      </div>
    </gl-form>
  </div>
</template>
