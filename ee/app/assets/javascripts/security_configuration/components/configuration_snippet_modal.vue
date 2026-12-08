<script>
import { GlModal, GlSprintf, GlLink } from '@gitlab/ui';
import ClipboardJS from 'clipboard';
import { getBaseURL, setUrlParams, visitUrl } from '~/lib/utils/url_utility';
import { __, sprintf, s__ } from '~/locale';
import { CODE_SNIPPET_SOURCE_URL_PARAM } from '~/ci/pipeline_editor/components/code_snippet_alert/constants';
import SourceEditor from '~/vue_shared/components/source_editor.vue';
import { CONFIGURATION_SNIPPET_MODAL_ID } from '../constants';

export default {
  name: 'ConfigurationSnippetModal',
  CONFIGURATION_SNIPPET_MODAL_ID,
  actionPrimary: {
    text: s__('SecurityConfiguration|Copy code and open .gitlab-ci.yml file'),
    attributes: { variant: 'confirm', id: 'copy-yaml-snippet-and-edit-button' },
  },
  actionSecondary: {
    text: s__('SecurityConfiguration|Copy code only'),
    attributes: { variant: 'default', id: 'copy-yaml-snippet-button' },
  },
  actionCancel: { text: __('Cancel') },
  components: {
    GlModal,
    GlSprintf,
    GlLink,
    SourceEditor,
  },
  props: {
    ciYamlEditUrl: {
      type: String,
      required: true,
    },
    yaml: {
      type: String,
      required: true,
    },
    redirectParam: {
      type: String,
      required: true,
    },
    scanType: {
      type: String,
      required: true,
    },
  },
  computed: {
    modalTitle() {
      return sprintf(s__('SecurityConfiguration|%{scanType} configuration code snippet'), {
        scanType: this.scanType,
      });
    },
    editorOptions() {
      return {
        readOnly: true,
        lineNumbers: 'off',
        folding: false,
        renderIndentGuides: false,
        renderLineHighlight: 'none',
        lineDecorationsWidth: 0,
        occurrencesHighlight: false,
        hideCursorInOverviewRuler: true,
        overviewRulerBorder: false,
      };
    },
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- show() is used in parent component
    show() {
      this.$refs.modal.show();
    },
    resetEditor() {
      this.$refs.editor.getEditor().layout();
    },
    onHide() {
      this.clipboard?.destroy();
    },
    copySnippet(andRedirect = true) {
      const id = andRedirect ? 'copy-yaml-snippet-and-edit-button' : 'copy-yaml-snippet-button';
      const clipboard = new ClipboardJS(`#${id}`, {
        text: () => this.yaml,
      });
      clipboard.on('success', () => {
        if (andRedirect) {
          const url = new URL(this.ciYamlEditUrl, getBaseURL());
          visitUrl(
            setUrlParams(
              {
                [CODE_SNIPPET_SOURCE_URL_PARAM]: this.redirectParam,
              },
              { url },
            ),
          );
        }
      });
    },
  },
};
</script>

<template>
  <gl-modal
    ref="modal"
    :action-primary="$options.actionPrimary"
    :action-secondary="$options.actionSecondary"
    :action-cancel="$options.actionCancel"
    :modal-id="$options.CONFIGURATION_SNIPPET_MODAL_ID"
    :title="modalTitle"
    @hide="onHide"
    @shown="resetEditor"
    @primary="copySnippet"
    @secondary="copySnippet(false)"
  >
    <p class="gl-text-subtle" data-testid="configuration-modal-help-text">
      <gl-sprintf
        :message="
          __(
            'This code snippet contains everything reflected in the configuration form. Copy and paste it into %{linkStart}.gitlab-ci.yml%{linkEnd} file and save your changes. Future %{scanType} scans will use these settings.',
          )
        "
      >
        <template #link="{ content }">
          <gl-link :href="ciYamlEditUrl" target="_blank">
            {{ content }}
          </gl-link>
        </template>
        <template #scanType>
          {{ scanType }}
        </template>
      </gl-sprintf>
    </p>

    <div class="gl-h-full gl-w-full gl-border-1 gl-border-solid gl-border-default">
      <source-editor ref="editor" :value="yaml" file-name="*.yml" :editor-options="editorOptions" />
    </div>
  </gl-modal>
</template>
