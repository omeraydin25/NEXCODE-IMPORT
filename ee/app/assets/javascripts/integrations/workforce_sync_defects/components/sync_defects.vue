<script>
import {
  GlAlert,
  GlCollapsibleListbox,
  GlKeysetPagination,
  GlLoadingIcon,
  GlTable,
} from '@gitlab/ui';
import { s__, sprintf } from '~/locale';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import {
  PAGE_SIZE,
  REASON_LABELS,
  SUBJECT_KIND_ALL,
  SUBJECT_KIND_FILTER_ITEMS,
  SUBJECT_KIND_LABELS,
  SUBJECT_KIND_MEMBERSHIP,
} from '../constants';
import workforceSyncDefectsQuery from '../graphql/workforce_sync_defects.query.graphql';

const FIELDS = [
  { key: 'subjectKind', label: s__('WorkforceSyncDefects|Type') },
  { key: 'reason', label: s__('WorkforceSyncDefects|Reason') },
  { key: 'location', label: s__('WorkforceSyncDefects|Record') },
];

export default {
  name: 'WorkforceSyncDefects',
  components: {
    GlAlert,
    GlCollapsibleListbox,
    GlKeysetPagination,
    GlLoadingIcon,
    GlTable,
  },
  inject: ['groupFullPath'],
  data() {
    return {
      defects: { nodes: [], pageInfo: {} },
      subjectKind: SUBJECT_KIND_ALL,
      cursor: { first: PAGE_SIZE },
      hasError: false,
    };
  },
  apollo: {
    defects: {
      query: workforceSyncDefectsQuery,
      variables() {
        return {
          fullPath: this.groupFullPath,
          subjectKind: this.subjectKind === SUBJECT_KIND_ALL ? null : this.subjectKind,
          ...this.cursor,
        };
      },
      update(data) {
        return data.group?.workforceSyncDefects ?? { nodes: [], pageInfo: {} };
      },
      error(error) {
        this.hasError = true;
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    isLoading() {
      return this.$apollo.queries.defects.loading;
    },
    showPagination() {
      const { hasNextPage, hasPreviousPage } = this.defects.pageInfo;

      return Boolean(hasNextPage || hasPreviousPage);
    },
  },
  methods: {
    onSubjectKindSelect(subjectKind) {
      this.subjectKind = subjectKind;
      this.showPage({ first: PAGE_SIZE });
    },
    onNext(after) {
      this.showPage({ first: PAGE_SIZE, after });
    },
    onPrev(before) {
      this.showPage({ last: PAGE_SIZE, before });
    },
    showPage(cursor) {
      this.hasError = false;
      this.cursor = cursor;
    },
    retry() {
      this.hasError = false;
      // A failed refetch also rejects here; the query's error hook already handles it.
      this.$apollo.queries.defects.refetch().catch(() => {});
    },
    subjectKindLabel({ subjectKind }) {
      return SUBJECT_KIND_LABELS[subjectKind] ?? subjectKind;
    },
    // Reasons are an open set, so a reason added on the backend shows its raw value until it gets a label.
    reasonLabel({ reason }) {
      return REASON_LABELS[reason] ?? reason;
    },
    // The location is rendered as text, which Vue escapes, so sprintf must not escape it as well.
    location({ subjectKind, externalXid, relatedXid, rowNumber }) {
      if (!externalXid) {
        return sprintf(s__('WorkforceSyncDefects|Row %{rowNumber}'), { rowNumber }, false);
      }

      if (subjectKind !== SUBJECT_KIND_MEMBERSHIP) {
        return externalXid;
      }

      if (!relatedXid) {
        return sprintf(
          s__('WorkforceSyncDefects|Person %{personId}'),
          { personId: externalXid },
          false,
        );
      }

      return sprintf(
        s__('WorkforceSyncDefects|Person %{personId}, workforce unit %{unitId}'),
        { personId: externalXid, unitId: relatedXid },
        false,
      );
    },
  },
  FIELDS,
  SUBJECT_KIND_FILTER_ITEMS,
};
</script>

<template>
  <div>
    <div class="gl-mb-4 gl-flex gl-flex-wrap gl-items-end gl-justify-between gl-gap-3">
      <div>
        <h2 class="gl-heading-3 !gl-mb-2">{{ s__('WorkforceSyncDefects|Sync defects') }}</h2>
        <p class="gl-mb-0 gl-text-subtle">
          {{
            s__(
              'WorkforceSyncDefects|Records the latest sync skipped or only partly synced. Fix them in the reports, then sync again.',
            )
          }}
        </p>
      </div>
      <span id="workforce-sync-defects-filter-label" class="gl-sr-only">
        {{ s__('WorkforceSyncDefects|Filter by type') }}
      </span>
      <gl-collapsible-listbox
        :items="$options.SUBJECT_KIND_FILTER_ITEMS"
        :selected="subjectKind"
        :header-text="s__('WorkforceSyncDefects|Filter by type')"
        toggle-aria-labelled-by="workforce-sync-defects-filter-label"
        data-testid="subject-kind-filter"
        @select="onSubjectKindSelect"
      />
    </div>

    <gl-alert
      v-if="hasError"
      variant="danger"
      :dismissible="false"
      :primary-button-text="s__('WorkforceSyncDefects|Try again')"
      class="gl-mb-4"
      @primary-action="retry"
    >
      {{ s__('WorkforceSyncDefects|Could not load the sync defects.') }}
    </gl-alert>

    <gl-table
      v-else
      :items="defects.nodes"
      :fields="$options.FIELDS"
      :busy="isLoading"
      :aria-label="s__('WorkforceSyncDefects|Sync defects')"
      :empty-text="s__('WorkforceSyncDefects|The latest sync found no defects.')"
      show-empty
      stacked="sm"
    >
      <template #table-busy>
        <gl-loading-icon size="md" />
      </template>
      <template #cell(subjectKind)="{ item }">{{ subjectKindLabel(item) }}</template>
      <template #cell(reason)="{ item }">{{ reasonLabel(item) }}</template>
      <template #cell(location)="{ item }">{{ location(item) }}</template>
    </gl-table>

    <div v-if="showPagination && !hasError" class="gl-mt-4 gl-flex gl-justify-center">
      <gl-keyset-pagination
        v-bind="defects.pageInfo"
        :disabled="isLoading"
        @next="onNext"
        @prev="onPrev"
      />
    </div>
  </div>
</template>
