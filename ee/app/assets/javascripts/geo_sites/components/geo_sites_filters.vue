<script>
import { GlTabs, GlTab, GlBadge, GlSearchBoxByType } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapGetters, mapActions, mapState } from 'vuex';
import { setUrlParams, updateHistory } from '~/lib/utils/url_utility';
import { s__ } from '~/locale';
import { HEALTH_STATUS_UI, STATUS_FILTER_QUERY_PARAM } from 'ee/geo_sites/constants';

export default {
  name: 'GeoSitesFilters',
  components: {
    GlTabs,
    GlTab,
    GlBadge,
    GlSearchBoxByType,
  },
  props: {
    totalSites: {
      type: Number,
      required: false,
      default: 0,
    },
  },
  computed: {
    ...mapGetters(['countSitesForStatus']),
    ...mapState(['searchFilter']),
    search: {
      get() {
        return this.searchFilter;
      },
      set(search) {
        this.setSearchFilter(search);
      },
    },
    tabs() {
      const ALL_TAB = { text: s__('Geo|All'), count: this.totalSites, status: null };
      const tabs = [ALL_TAB];

      Object.entries(HEALTH_STATUS_UI).forEach(([status, tab]) => {
        const count = this.countSitesForStatus(status);

        if (count) {
          tabs.push({ ...tab, count, status });
        }
      });

      return tabs;
    },
  },
  watch: {
    searchFilter(search) {
      updateHistory({ url: setUrlParams({ search: search || null }), replace: true });
    },
  },
  methods: {
    ...mapActions(['setStatusFilter', 'setSearchFilter']),
    tabChange(tabIndex) {
      this.setStatusFilter(this.tabs[tabIndex]?.status);
    },
  },
  STATUS_FILTER_QUERY_PARAM,
};
</script>

<template>
  <gl-tabs
    class="geo-site-filter-grid-columns gl-grid"
    sync-active-tab-with-query-params
    :query-param-name="$options.STATUS_FILTER_QUERY_PARAM"
    data-testid="geo-sites-filter"
    @input="tabChange"
  >
    <gl-tab v-for="tab in tabs" :key="tab.text" :query-param-value="tab.status">
      <template #title>
        <span>{{ tab.text }}</span>
        <gl-badge class="gl-tab-counter-badge">{{ tab.count }}</gl-badge>
      </template>
    </gl-tab>
    <div class="gl-border-b-1 gl-border-default gl-pb-3 gl-border-b-solid">
      <gl-search-box-by-type v-model="search" :placeholder="s__('Geo|Filter Geo sites')" />
    </div>
  </gl-tabs>
</template>
