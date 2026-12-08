<script>
import { GlLabel, GlLink } from '@gitlab/ui';
import { getTimeago } from '~/lib/utils/datetime_utility';
import { mergeUrlParams, queryToObject } from '~/lib/utils/url_utility';
import { s__, __, sprintf } from '~/locale';
import ListItem from '~/vue_shared/components/registry/list_item.vue';
import { SORT_UPDATED_AT } from '../constants';
import AbuseCategory from './abuse_category.vue';

export default {
  name: 'AbuseReportRow',
  components: {
    GlLabel,
    GlLink,
    ListItem,
    AbuseCategory,
  },
  i18n: {
    deletedUser: s__('AbuseReports|Deleted user'),
  },
  props: {
    report: {
      type: Object,
      required: true,
    },
  },
  computed: {
    displayDate() {
      const { sort } = queryToObject(window.location.search);
      const { createdAt, updatedAt } = this.report;
      const { template, timeAgo } = Object.values(SORT_UPDATED_AT.sortDirection).includes(sort)
        ? { template: __('Updated %{timeAgo}'), timeAgo: updatedAt }
        : { template: __('Created %{timeAgo}'), timeAgo: createdAt };

      return sprintf(template, { timeAgo: getTimeago().format(timeAgo) });
    },
    title() {
      const { reportedUser, category, reporter, count } = this.report;

      const reportedUserName = reportedUser?.name || this.$options.i18n.deletedUser;
      const reporterName = reporter?.name || this.$options.i18n.deletedUser;

      const i18nRowCount =
        count > 1
          ? s__('AbuseReports|%{reportedUser} reported for %{category} by %{count} users')
          : s__('AbuseReports|%{reportedUser} reported for %{category} by %{reporter}');

      return sprintf(i18nRowCount, {
        reportedUser: reportedUserName,
        reporter: reporterName,
        category,
        count,
      });
    },
  },
  methods: {
    labelTarget(labelName) {
      return mergeUrlParams({ 'label_name[]': labelName }, window.location.href);
    },
  },
};
</script>

<template>
  <list-item data-testid="abuse-report-row">
    <template #left-primary>
      <gl-link
        :href="report.reportPath"
        class="gl-font-normal gl-text-default"
        data-testid="abuse-report-title"
      >
        {{ title }}
      </gl-link>
    </template>
    <template #left-secondary>
      <abuse-category :category="report.category" class="gl-mr-2" />
      <gl-label
        v-for="label in report.labels"
        :key="label.id"
        class="gl-mr-2"
        :background-color="label.color"
        :title="label.title"
        :target="labelTarget(label.title)"
      />
    </template>

    <template #right-secondary>
      <div data-testid="abuse-report-date">{{ displayDate }}</div>
    </template>
  </list-item>
</template>
