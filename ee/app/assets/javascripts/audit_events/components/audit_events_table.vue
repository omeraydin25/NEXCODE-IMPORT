<script>
import { GlKeysetPagination, GlTable } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import EmptyResult from '~/vue_shared/components/empty_result.vue';
import { getParameterValues, setUrlParams, visitUrl } from '~/lib/utils/url_utility';
import { s__ } from '~/locale';
import UserDate from '~/vue_shared/components/user_date.vue';
import { LONG_DATE_FORMAT_WITH_TZ } from '~/vue_shared/constants';

import ActionTableCell from './table_cells/action_table_cell.vue';
import AuditEventDetailsDrawer from './audit_event_details_drawer.vue';
import UrlTableCell from './table_cells/url_table_cell.vue';

export default {
  name: 'AuditEventsTable',
  components: {
    ActionTableCell,
    AuditEventDetailsDrawer,
    GlTable,
    GlKeysetPagination,
    EmptyResult,
    UrlTableCell,
    UserDate,
  },
  props: {
    events: {
      type: Array,
      required: false,
      default: () => [],
    },
    isLastPage: {
      type: Boolean,
      required: false,
      default: false,
    },
    showDetailsDrawer: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      selectedEvent: null,
      isDrawerOpen: false,
      detailsHintId: uniqueId('audit-event-details-hint-'),
    };
  },
  computed: {
    displayTable() {
      return this.events.length > 0;
    },
    hasPreviousPage() {
      return this.getCurrentPage() > 1;
    },
    hasNextPage() {
      return !this.isLastPage;
    },
    tableRowClass() {
      return this.showDetailsDrawer ? 'gl-cursor-pointer' : '';
    },
    tableListeners() {
      // Unlike `@row-clicked` on <gl-table> in the template, this kebab-case key keeps rows
      // focusable with the Vue 3 compiler. After GitLab picks up the GitLab UI fix, either works:
      // https://gitlab.com/gitlab-org/gitlab-services/design.gitlab.com/-/merge_requests/6766
      return this.showDetailsDrawer ? { 'row-clicked': this.onRowClick } : {};
    },
  },
  methods: {
    getCurrentPage() {
      return parseInt(getParameterValues('page')[0], 10) || 1;
    },
    onPrev() {
      visitUrl(setUrlParams({ page: this.getCurrentPage() - 1 }));
    },
    onNext() {
      visitUrl(setUrlParams({ page: this.getCurrentPage() + 1 }));
    },
    tableRowAttributes() {
      if (!this.showDetailsDrawer) {
        return {};
      }
      // No role="button": it removes the row's table semantics, and GlTable then ignores clicks
      // on cell content. GlTable already makes rows with a row-clicked listener focusable.
      return { 'data-testid': 'audit-event-row', 'aria-describedby': this.detailsHintId };
    },
    onRowClick(event) {
      if (!this.showDetailsDrawer) {
        return;
      }
      this.selectedEvent = event;
      this.isDrawerOpen = true;
    },
    onDrawerClose() {
      this.isDrawerOpen = false;
      this.selectedEvent = null;
    },
  },
  fields: [
    {
      key: 'author',
      label: s__('AuditLogs|Author'),
    },
    {
      key: 'object',
      label: s__('AuditLogs|Object'),
    },
    {
      key: 'action',
      label: s__('AuditLogs|Action'),
    },
    {
      key: 'target',
      label: s__('AuditLogs|Target'),
    },
    {
      key: 'ip_address',
      label: s__('AuditLogs|IP Address'),
      thStyle: { width: '20%' },
    },
    {
      key: 'date',
      label: s__('AuditLogs|Date'),
      thStyle: { width: '20%' },
      isRowHeader: true,
    },
  ],
  dateTimeFormat: LONG_DATE_FORMAT_WITH_TZ,
};
</script>

<template>
  <div v-if="displayTable" class="audit-log-table" data-testid="audit-log-table">
    <gl-table
      class="gl-table-no-top-border"
      table-class="gl-table-layout-fixed"
      :fields="$options.fields"
      :items="events"
      show-empty
      stacked="md"
      :tbody-tr-attr="tableRowAttributes"
      :tbody-tr-class="tableRowClass"
      v-on="tableListeners"
    >
      <template #cell(author)="{ value: { url, name, removed } }">
        <url-table-cell :url="url" :name="name" :removed="removed" />
      </template>
      <template #cell(object)="{ value: { url, name } }">
        <url-table-cell :url="url" :name="name" />
      </template>
      <template #cell(action)="{ value }">
        <action-table-cell :text="value" />
      </template>
      <template #cell(target)="{ value }">
        <span class="gl-wrap-anywhere">{{ value }}</span>
      </template>
      <template #cell(date)="{ value }">
        <user-date :date="value" :date-format="$options.dateTimeFormat" />
      </template>
    </gl-table>
    <span v-if="showDetailsDrawer" :id="detailsHintId" hidden>
      {{ s__('AuditLogs|Show event details') }}
    </span>
    <gl-keyset-pagination
      class="gl-my-6 gl-flex gl-justify-center"
      :has-previous-page="hasPreviousPage"
      :has-next-page="hasNextPage"
      @prev="onPrev"
      @next="onNext"
    />
    <audit-event-details-drawer
      v-if="showDetailsDrawer"
      :event="selectedEvent"
      :open="isDrawerOpen"
      @close="onDrawerClose"
    />
  </div>
  <empty-result v-else type="filter" />
</template>
