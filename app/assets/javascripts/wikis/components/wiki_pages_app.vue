<script>
import { GlButton, GlTooltipDirective } from '@gitlab/ui';
import { __ } from '~/locale';
import { mergeUrlParams } from '~/lib/utils/url_utility';
import PanelActionsPortal from '~/vue_shared/components/panel_actions_portal.vue';
import {
  WIKI_PAGES_FILTER_PAGES,
  WIKI_PAGES_SORT_DIRECTION_ASC,
  WIKI_PAGES_SORT_DIRECTION_DESC,
} from '../constants';
import WikiMoreDropdown from './wiki_more_dropdown.vue';
import WikiPagesList from './wiki_pages_list.vue';

export default {
  name: 'WikiPagesApp',
  components: {
    GlButton,
    PanelActionsPortal,
    WikiMoreDropdown,
    WikiPagesList,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  inject: ['canCreate', 'newPageUrl', 'pagesUrl', 'sortDirection'],
  computed: {
    isDescending() {
      return this.sortDirection === WIKI_PAGES_SORT_DIRECTION_DESC;
    },
    sortTitle() {
      return this.isDescending ? __('Sort direction: Descending') : __('Sort direction: Ascending');
    },
    sortIcon() {
      return this.isDescending ? 'sort-highest' : 'sort-lowest';
    },
    sortUrl() {
      return mergeUrlParams(
        {
          direction: this.isDescending
            ? WIKI_PAGES_SORT_DIRECTION_ASC
            : WIKI_PAGES_SORT_DIRECTION_DESC,
        },
        this.pagesUrl,
      );
    },
  },
  WIKI_PAGES_FILTER_PAGES,
};
</script>

<template>
  <div>
    <panel-actions-portal>
      <gl-button
        v-if="canCreate"
        variant="confirm"
        size="small"
        :href="newPageUrl"
        data-testid="wiki-new-page-button"
      >
        {{ s__('Wiki|New page') }}
      </gl-button>
      <wiki-more-dropdown />
    </panel-actions-portal>

    <wiki-pages-list
      :heading="s__('Wiki|Wiki pages')"
      :filter="$options.WIKI_PAGES_FILTER_PAGES"
      :sort-direction="sortDirection"
    >
      <template #actions>
        <div>
          <gl-button
            v-gl-tooltip
            :title="sortTitle"
            :aria-label="sortTitle"
            :icon="sortIcon"
            :href="sortUrl"
            data-testid="wiki-pages-sort-button"
          />
        </div>
      </template>
    </wiki-pages-list>
  </div>
</template>
