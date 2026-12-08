<script>
import { GlLink, GlTableLite } from '@gitlab/ui';
import { __, s__, sprintf } from '~/locale';
import { mergeUrlParams } from '~/lib/utils/url_utility';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';

export default {
  name: 'WikiHistoryTable',
  components: {
    GlLink,
    GlTableLite,
    TimeAgoTooltip,
  },
  inject: ['pagePath', 'diffPath'],
  props: {
    versions: {
      type: Array,
      required: true,
    },
    totalCount: {
      type: Number,
      required: true,
    },
    offset: {
      type: Number,
      required: true,
    },
  },
  computed: {
    items() {
      return this.versions.map((version, index) => ({
        ...version,
        versionNumber: this.totalCount - (this.offset + index),
      }));
    },
  },
  methods: {
    // eslint-disable-next-line vue/no-unused-properties -- called via $refs by WikiHistoryApp after a page change
    focus() {
      this.$refs.table.$el.focus({ preventScroll: true });
    },
    versionLabel({ versionNumber }) {
      return sprintf(s__('Wiki|v%{version}'), { version: versionNumber });
    },
    versionUrl({ sha, versionNumber }) {
      return mergeUrlParams({ version_id: sha, version_number: versionNumber }, this.pagePath);
    },
    diffUrl({ sha }) {
      return mergeUrlParams({ version_id: sha }, this.diffPath);
    },
  },
  fields: [
    { key: 'version', label: __('Version') },
    { key: 'author', label: __('Author') },
    { key: 'diff', label: __('Diff') },
    { key: 'lastUpdated', label: __('Last updated') },
  ],
};
</script>

<template>
  <div class="table-holder" data-testid="wiki-history-table">
    <gl-table-lite
      ref="table"
      :aria-label="__('Versions')"
      tabindex="-1"
      :fields="$options.fields"
      :items="items"
      primary-key="sha"
      stacked="sm"
      table-class="-gl-mt-1 -gl-mb-2 wiki-history focus-visible:gl-focus"
      thead-class="gl-hidden @md/panel:gl-table-header-group"
    >
      <template #cell(version)="{ item }">
        <gl-link :href="versionUrl(item)" data-testid="wiki-history-version-link">
          {{ versionLabel(item) }}
        </gl-link>
      </template>
      <template #cell(author)="{ item }">
        {{ item.authorName }}
      </template>
      <template #cell(diff)="{ item }">
        <div class="commit-content">
          <gl-link :href="diffUrl(item)" :title="item.message" data-testid="wiki-history-diff-link">
            {{ item.message }}
          </gl-link>
        </div>
      </template>
      <template #cell(lastUpdated)="{ item }">
        <time-ago-tooltip v-if="item.authoredDate" :time="item.authoredDate" />
      </template>
    </gl-table-lite>
  </div>
</template>
