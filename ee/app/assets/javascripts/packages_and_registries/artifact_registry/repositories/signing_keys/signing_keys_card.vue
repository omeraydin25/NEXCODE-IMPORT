<script>
import { GlBadge, GlKeysetPagination, GlTableLite } from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import { CELL_CLASS, SIGNING_KEY_ALGORITHM_LABELS } from '../../constants';

export default {
  name: 'ArtifactRegistrySigningKeysCard',
  components: {
    ClipboardButton,
    CrudComponent,
    GlBadge,
    GlKeysetPagination,
    GlTableLite,
  },
  props: {
    title: {
      type: String,
      required: true,
    },
    caption: {
      type: String,
      required: true,
    },
    emptyText: {
      type: String,
      required: true,
    },
    signingKeys: {
      type: Object,
      required: false,
      default: null,
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    paginationDisabled: {
      type: Boolean,
      required: false,
      default: false,
    },
    canAdd: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['prev', 'next'],
  computed: {
    keys() {
      return this.signingKeys?.nodes ?? [];
    },
    pageInfo() {
      return this.signingKeys?.pageInfo ?? {};
    },
    hasPages() {
      return Boolean(this.pageInfo.hasNextPage || this.pageInfo.hasPreviousPage);
    },
  },
  methods: {
    algorithmLabel(algorithm) {
      return SIGNING_KEY_ALGORITHM_LABELS[algorithm] ?? algorithm;
    },
    focusAddButton() {
      this.$nextTick(() => this.$el.querySelector('[data-testid="crud-form-toggle"]')?.focus());
    },
    copyTitle(name) {
      return sprintf(s__('ArtifactRegistry|Copy fingerprint of %{name}'), { name });
    },
  },
  fields: [
    { key: 'name', label: s__('ArtifactRegistry|Name'), tdClass: CELL_CLASS, isRowHeader: true },
    { key: 'fingerprint', label: s__('ArtifactRegistry|Fingerprint'), tdClass: CELL_CLASS },
    { key: 'algorithm', label: s__('ArtifactRegistry|Algorithm'), tdClass: CELL_CLASS },
  ],
};
</script>

<template>
  <crud-component
    :title="title"
    title-tag="h3"
    :is-loading="isLoading"
    body-class="!gl-m-0"
    data-testid="signing-keys-card"
    :toggle-text="canAdd ? s__('ArtifactRegistry|Add key') : null"
    @hide-form="focusAddButton"
  >
    <template v-if="canAdd" #form="{ hideForm }">
      <slot name="form" :hide-form="hideForm" />
    </template>

    <template v-if="!keys.length" #empty>{{ emptyText }}</template>

    <gl-table-lite :fields="$options.fields" :items="keys" class="gl-mb-0 [&>caption]:gl-sr-only">
      <template #table-caption>{{ caption }}</template>

      <template #cell(name)="{ item }">
        <span data-testid="signing-key-name">{{ item.name }}</span>
        <gl-badge v-if="item.default" class="gl-ml-2" data-testid="signing-key-default-badge">
          {{ s__('ArtifactRegistry|Default') }}
        </gl-badge>
      </template>

      <template #cell(fingerprint)="{ item }">
        <div class="gl-flex gl-items-center gl-gap-2">
          <span class="gl-break-all gl-font-monospace" data-testid="signing-key-fingerprint">{{
            item.fingerprint
          }}</span>
          <clipboard-button
            :text="item.fingerprint"
            :title="copyTitle(item.name)"
            category="tertiary"
            size="small"
            class="gl-shrink-0"
          />
        </div>
      </template>

      <template #cell(algorithm)="{ item }">
        <span data-testid="signing-key-algorithm">{{ algorithmLabel(item.algorithm) }}</span>
      </template>
    </gl-table-lite>

    <template v-if="hasPages" #pagination>
      <gl-keyset-pagination
        v-bind="pageInfo"
        :disabled="paginationDisabled"
        @prev="$emit('prev', $event)"
        @next="$emit('next', $event)"
      />
    </template>
  </crud-component>
</template>
