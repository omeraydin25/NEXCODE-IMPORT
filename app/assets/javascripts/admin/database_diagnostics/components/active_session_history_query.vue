<script>
import { GlButton, GlTruncate } from '@gitlab/ui';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';

// Keyboard users cannot reach the tooltip, so every query can expand in place. A
// tooltip for longer or multi-line text would cover the page, so those get none.
const TOOLTIP_TEXT_LIMIT = 200;

export default {
  name: 'ActiveSessionHistoryQuery',
  components: { ClipboardButton, GlButton, GlTruncate },
  props: {
    // A row from the endpoints: query_id is null for load not attributed to a query.
    query: {
      type: Object,
      required: true,
    },
  },
  data() {
    return { isExpanded: false };
  },
  computed: {
    isLongQuery() {
      const { query_text: queryText } = this.query;

      return queryText.length > TOOLTIP_TEXT_LIMIT || queryText.includes('\n');
    },
  },
};
</script>

<template>
  <span v-if="query.query_id === null" class="gl-text-subtle" data-testid="unattributed">
    {{ s__('DatabaseDiagnostics|Not attributed to a query') }}
  </span>
  <div v-else>
    <span
      v-if="query.query_text && isExpanded"
      class="gl-whitespace-pre-wrap gl-break-words gl-font-monospace"
      data-testid="query-text"
      >{{ query.query_text }}</span
    >
    <gl-truncate
      v-else-if="query.query_text"
      :text="query.query_text"
      :with-tooltip="!isLongQuery"
      class="gl-font-monospace"
      data-testid="query-text"
    />
    <span v-else class="gl-text-subtle">
      {{ s__('DatabaseDiagnostics|Query text not available') }}
    </span>
    <div
      class="gl-flex gl-flex-wrap gl-items-center gl-gap-x-3 gl-text-sm gl-text-subtle"
      data-testid="query-id"
    >
      <span>{{
        sprintf(s__('DatabaseDiagnostics|Query ID: %{queryId}'), { queryId: query.query_id })
      }}</span>
      <template v-if="query.query_text">
        <gl-button
          variant="link"
          size="small"
          :aria-expanded="String(isExpanded)"
          data-testid="toggle-query-text"
          @click="isExpanded = !isExpanded"
        >
          {{
            isExpanded
              ? s__('DatabaseDiagnostics|Hide full query')
              : s__('DatabaseDiagnostics|Show full query')
          }}
        </gl-button>
        <clipboard-button
          :text="query.query_text"
          :title="s__('DatabaseDiagnostics|Copy query')"
          category="tertiary"
          size="small"
        />
      </template>
    </div>
  </div>
</template>
