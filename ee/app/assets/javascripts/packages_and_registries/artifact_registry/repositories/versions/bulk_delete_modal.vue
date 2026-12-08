<script>
import { GlAlert } from '@gitlab/ui';
import {
  VERSION_LIST_FAMILY_CONTAINERS,
  VERSION_LIST_FAMILY_PACKAGES,
} from 'ee/packages_and_registries/artifact_registry/constants';
import { formattedCount } from 'ee/packages_and_registries/artifact_registry/utils';
import { n__, s__, sprintf } from '~/locale';
import ConfirmDangerModal from '~/vue_shared/components/confirm_danger/confirm_danger_modal.vue';

const MODAL_ID = 'artifact-registry-bulk-delete-modal';

const BULK_DELETE_PHRASE = 'delete';

export default {
  name: 'ArtifactRegistryBulkDeleteModal',
  components: {
    ConfirmDangerModal,
    GlAlert,
  },
  // `ConfirmDangerModal` reads its button copy by injection, not props.
  provide() {
    return {
      confirmButtonText:
        this.family === VERSION_LIST_FAMILY_CONTAINERS
          ? s__('ArtifactRegistry|Delete manifests')
          : s__('ArtifactRegistry|Delete versions'),
    };
  },
  model: {
    prop: 'visible',
    event: 'change',
  },
  props: {
    visible: {
      type: Boolean,
      required: false,
      default: false,
    },
    // `provide()` reads this once, at creation, so the button copy does not follow a change. Key
    // the dialog on `family` rather than change it on a mounted instance.
    family: {
      type: String,
      required: true,
      validator: (family) =>
        [VERSION_LIST_FAMILY_PACKAGES, VERSION_LIST_FAMILY_CONTAINERS].includes(family),
    },
    count: {
      type: Number,
      required: true,
    },
    skipsManifests: {
      type: Boolean,
      required: false,
      default: false,
    },
    // The page sets this on every confirm and clears it when the mutation settles. A confirm does
    // not close the dialog: `ConfirmDangerModal` closes it when this goes from true to false.
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change', 'confirm'],
  data() {
    return { shown: this.snapshot() };
  },
  computed: {
    readsManifests() {
      return this.family === VERSION_LIST_FAMILY_CONTAINERS;
    },
    title() {
      return this.readsManifests
        ? s__('ArtifactRegistry|Delete manifests?')
        : s__('ArtifactRegistry|Delete versions?');
    },
    warnsSkip() {
      return this.readsManifests && this.shown.skipsManifests;
    },
    body() {
      if (this.warnsSkip) {
        return s__(
          'ArtifactRegistry|This action permanently deletes the selected manifests and all of their tags. This action cannot be undone.',
        );
      }

      const body = this.readsManifests
        ? n__(
            'ArtifactRegistry|This action permanently deletes %{count} manifest and all of its tags. This action cannot be undone.',
            'ArtifactRegistry|This action permanently deletes %{count} manifests and all of their tags. This action cannot be undone.',
            this.shown.count,
          )
        : n__(
            'ArtifactRegistry|This action permanently deletes %{count} version and all of its files. This action cannot be undone.',
            'ArtifactRegistry|This action permanently deletes %{count} versions and all of their files. This action cannot be undone.',
            this.shown.count,
          );

      return sprintf(body, { count: formattedCount(this.shown.count) });
    },
  },
  watch: {
    // Held from the open, so the copy does not change while the dialog fades on a cleared selection.
    visible(visible) {
      if (visible) this.shown = this.snapshot();
    },
  },
  methods: {
    snapshot() {
      return { count: this.count, skipsManifests: this.skipsManifests };
    },
    confirm(event) {
      event?.preventDefault();
      if (this.loading) return;

      this.$emit('confirm');
    },
  },
  modalId: MODAL_ID,
  phrase: BULK_DELETE_PHRASE,
};
</script>

<template>
  <confirm-danger-modal
    :visible="visible"
    :modal-id="$options.modalId"
    :modal-title="title"
    :phrase="$options.phrase"
    :confirm-loading="loading"
    @confirm="confirm"
    @change="$emit('change', $event)"
  >
    <template #modal-body>
      <gl-alert
        v-if="warnsSkip"
        variant="warning"
        :title="s__('ArtifactRegistry|Some manifests won\'t be deleted')"
        :dismissible="false"
        class="gl-mb-4"
      >
        {{
          s__(
            'ArtifactRegistry|Manifests that belong to an unselected index will be skipped. To delete them, select or delete their parent index first.',
          )
        }}
      </gl-alert>
      <p data-testid="confirm-danger-warning">{{ body }}</p>
    </template>
  </confirm-danger-modal>
</template>
