<script>
import { GlSprintf } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import ConfirmDangerModal from '~/vue_shared/components/confirm_danger/confirm_danger_modal.vue';
import {
  artifactDeleteCopy,
  artifactDeleteLabel,
} from 'ee/packages_and_registries/artifact_registry/utils';

export default {
  name: 'ArtifactRegistryDeleteArtifactModal',
  components: {
    ConfirmDangerModal,
    GlSprintf,
  },
  provide() {
    return { confirmButtonText: artifactDeleteLabel(this.format) };
  },
  model: {
    prop: 'target',
    event: 'change',
  },
  props: {
    target: {
      type: Object,
      required: false,
      default: null,
    },
    format: {
      type: String,
      required: true,
    },
    modalId: {
      type: String,
      required: false,
      default: () => uniqueId('artifact-registry-delete-artifact-modal-'),
    },
  },
  emits: ['change', 'confirm'],
  data() {
    return { artifact: this.target };
  },
  computed: {
    copy() {
      return artifactDeleteCopy(this.artifact, this.format);
    },
  },
  watch: {
    target(target) {
      if (target) this.artifact = target;
    },
  },
  methods: {
    onChange(visible) {
      if (!visible) this.$emit('change', null);
    },
  },
};
</script>

<template>
  <confirm-danger-modal
    :visible="Boolean(target)"
    :modal-id="modalId"
    :modal-title="copy.title"
    :phrase="copy.name"
    :phrase-label="copy.phraseLabel"
    @confirm="$emit('confirm', target)"
    @change="onChange"
  >
    <template #modal-body>
      <p class="gl-wrap-anywhere" data-testid="confirm-danger-warning">
        <gl-sprintf :message="copy.body">
          <template #name>
            <strong>{{ copy.name }}</strong>
          </template>
        </gl-sprintf>
      </p>
    </template>
  </confirm-danger-modal>
</template>
