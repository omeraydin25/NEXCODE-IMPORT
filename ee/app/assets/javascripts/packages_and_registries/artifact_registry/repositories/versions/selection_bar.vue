<script>
import { GlButton } from '@gitlab/ui';
import {
  VERSION_LIST_FAMILY_CONTAINERS,
  VERSION_LIST_FAMILY_PACKAGES,
} from 'ee/packages_and_registries/artifact_registry/constants';
import { formattedCount } from 'ee/packages_and_registries/artifact_registry/utils';
import { n__, s__, sprintf } from '~/locale';
import { selectionOffer } from './bulk_delete';

export default {
  name: 'ArtifactRegistrySelectionBar',
  components: {
    GlButton,
  },
  props: {
    family: {
      type: String,
      required: true,
      validator: (family) =>
        [VERSION_LIST_FAMILY_PACKAGES, VERSION_LIST_FAMILY_CONTAINERS].includes(family),
    },
    selectedCount: {
      type: Number,
      required: true,
    },
    selecting: {
      type: Boolean,
      required: false,
      default: false,
    },
    // `{ count, hasMore }` while the offer applies; null otherwise, or when its read failed.
    matchingCount: {
      type: Object,
      required: false,
      default: null,
    },
    filtered: {
      type: Boolean,
      required: false,
      default: false,
    },
    firstPage: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['clear', 'delete', 'select-matching'],
  computed: {
    isVisible() {
      return this.selecting || this.selectedCount > 0;
    },
    status() {
      if (this.selecting) return s__('ArtifactRegistry|Selecting…');
      if (!this.selectedCount) return '';

      return sprintf(
        n__(
          'ArtifactRegistry|%{count} selected',
          'ArtifactRegistry|%{count} selected',
          this.selectedCount,
        ),
        { count: formattedCount(this.selectedCount) },
      );
    },
    // The names start with the visible copy, so a voice-control user can still say "Delete".
    deleteLabel() {
      return this.family === VERSION_LIST_FAMILY_CONTAINERS
        ? s__('ArtifactRegistry|Delete selected manifests')
        : s__('ArtifactRegistry|Delete selected versions');
    },
    clearLabel() {
      return this.family === VERSION_LIST_FAMILY_CONTAINERS
        ? s__('ArtifactRegistry|Clear all selected manifests')
        : s__('ArtifactRegistry|Clear all selected versions');
    },
    offer() {
      if (this.selecting) return null;

      return selectionOffer({
        family: this.family,
        matchingCount: this.matchingCount,
        filtered: this.filtered,
        firstPage: this.firstPage,
      });
    },
  },
};
</script>

<template>
  <div>
    <!-- Mounted while the bar is hidden: a live region added with its text is often not read. -->
    <span
      class="gl-sr-only"
      aria-live="polite"
      aria-atomic="true"
      data-testid="selection-announcement"
      >{{ status }}</span
    >

    <div
      v-if="isVisible"
      class="gl-mb-3 gl-flex gl-flex-wrap gl-items-center gl-gap-3 gl-rounded-base gl-bg-strong gl-px-4 gl-py-3"
      data-testid="selection-bar"
    >
      <span class="gl-font-bold" aria-hidden="true" data-testid="selection-status">{{
        status
      }}</span>
      <gl-button
        v-if="offer"
        variant="link"
        data-testid="select-matching"
        @click="$emit('select-matching')"
        >{{ offer }}</gl-button
      >
      <gl-button
        variant="link"
        :aria-label="clearLabel"
        data-testid="clear-selection"
        @click="$emit('clear')"
        >{{ __('Clear all') }}</gl-button
      >
      <gl-button
        variant="danger"
        :disabled="selecting"
        :aria-label="deleteLabel"
        class="gl-ml-auto"
        data-testid="delete-selection"
        @click="$emit('delete')"
        >{{ __('Delete') }}</gl-button
      >
    </div>
  </div>
</template>
