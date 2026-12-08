<!-- eslint-disable vue/multi-word-component-names -->
<script>
import { GlButton, GlTableLite, GlKeysetPagination } from '@gitlab/ui';
import { __, n__, sprintf, formatNumber } from '~/locale';
import { localeDateFormat } from '~/lib/utils/datetime/locale_dateformat';
import IndexLayout from '~/vue_shared/components/index_layout.vue';
import DeleteItem from './delete_item.vue';

export default {
  name: 'CustomEmojiList',
  components: {
    GlButton,
    GlTableLite,
    GlKeysetPagination,
    IndexLayout,
    DeleteItem,
  },
  props: {
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
    customEmojis: {
      type: Array,
      required: true,
    },
    pageInfo: {
      type: Object,
      required: true,
    },
    count: {
      type: Number,
      required: true,
    },
    userPermissions: {
      type: Object,
      required: true,
    },
  },
  emits: ['input'],
  computed: {
    caption() {
      return sprintf(
        n__('CustomEmoji|%{count} custom emoji', 'CustomEmoji|%{count} custom emoji', this.count),
        { count: formatNumber(this.count) },
      );
    },
  },
  methods: {
    prevPage() {
      this.$emit('input', {
        before: this.pageInfo.startCursor,
      });
    },
    nextPage() {
      this.$emit('input', {
        after: this.pageInfo.endCursor,
      });
    },
    formatDate(date) {
      return localeDateFormat.asDate.format(date);
    },
  },
  fields: [
    {
      key: 'emoji',
      label: __('Image'),
      thClass: '!gl-border-t-0',
      tdClass: '!gl-align-middle',
      columnWidth: '70px',
    },
    {
      key: 'name',
      label: __('Name'),
      thClass: '!gl-border-t-0',
      tdClass: '!gl-align-middle gl-font-monospace',
    },
    {
      key: 'created_at',
      label: __('Created date'),
      thClass: '!gl-border-t-0',
      tdClass: '!gl-align-middle',
      columnWidth: '25%',
    },
    {
      key: 'action',
      label: '',
      thClass: '!gl-border-t-0',
      columnWidth: '64px',
    },
  ],
};
</script>

<template>
  <index-layout
    :heading="__('Custom emoji')"
    :description="__('Custom emoji will be available to use in every project in the group.')"
    :loading="loading"
  >
    <template v-if="userPermissions.createCustomEmoji" #actions>
      <gl-button variant="confirm" :to="{ name: 'new' }" data-testid="new-custom-emoji-button">
        {{ __('New custom emoji') }}
      </gl-button>
    </template>

    <gl-table-lite :items="customEmojis" :fields="$options.fields" table-class="gl-table-fixed">
      <template #table-caption>{{ caption }}</template>
      <template #table-colgroup="scope">
        <col v-for="field in scope.fields" :key="field.key" :style="{ width: field.columnWidth }" />
      </template>
      <template #cell(emoji)="data">
        <gl-emoji
          :data-name="data.item.name"
          :data-fallback-src="data.item.url"
          data-unicode-version="custom"
        />
      </template>
      <template #cell(action)="data">
        <delete-item
          v-if="data.item.userPermissions.deleteCustomEmoji"
          :key="data.item.name"
          :emoji="data.item"
        />
      </template>
      <template #cell(created_at)="data">
        {{ formatDate(data.item.createdAt) }}
      </template>
      <template #cell(name)="data">
        <strong class="gl-str-truncated">:{{ data.item.name }}:</strong>
      </template>
    </gl-table-lite>
    <gl-keyset-pagination
      v-if="pageInfo.hasPreviousPage || pageInfo.hasNextPage"
      v-bind="pageInfo"
      class="gl-mt-4"
      @prev="prevPage"
      @next="nextPage"
    />
  </index-layout>
</template>
