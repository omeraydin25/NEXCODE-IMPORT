<script>
// eslint-disable-next-line no-restricted-imports
import { mapState, mapGetters } from 'vuex';
import { GlSprintf, GlLink, GlTooltipDirective } from '@gitlab/ui';
import { s__, __ } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';
import {
  ZOEKT_SEARCH_TYPE,
  ADVANCED_SEARCH_TYPE,
  BASIC_SEARCH_TYPE,
  SEARCH_LEVEL_PROJECT,
  SEARCH_LEVEL_GLOBAL,
  SEARCH_LEVEL_GROUP,
} from '~/search/store/constants';

import { SCOPE_BLOB } from '../../sidebar/constants';

export default {
  name: 'SearchTypeIndicator',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  zoektHelpUrl: helpPagePath('user/search/exact_code_search.md'),
  zoektSyntaxHelpUrl: helpPagePath('user/search/exact_code_search.md', {
    anchor: 'syntax',
  }),
  advancedSearchHelpUrl: helpPagePath('user/search/advanced_search.md'),
  advancedSearchSyntaxHelpUrl: helpPagePath('user/search/advanced_search.md', {
    anchor: 'syntax',
  }),
  components: {
    GlSprintf,
    GlLink,
  },
  computed: {
    ...mapState([
      'searchType',
      'advancedSearchAvailable',
      'zoektAvailable',
      'defaultBranchName',
      'query',
      'searchLevel',
      'query',
    ]),
    ...mapGetters(['currentScope']),
    isZoekt() {
      return this.searchType === ZOEKT_SEARCH_TYPE && this.currentScope === SCOPE_BLOB;
    },
    isAdvancedSearch() {
      return (
        this.searchType === ADVANCED_SEARCH_TYPE ||
        (this.searchType === ZOEKT_SEARCH_TYPE && this.currentScope !== SCOPE_BLOB)
      );
    },
    enabledTestId() {
      if (this.isZoekt) {
        return 'zoekt-enabled';
      }
      if (this.isAdvancedSearch) {
        return 'advanced-enabled';
      }

      return 'basic-enabled';
    },
    disabledTestId() {
      return this.zoektAvailable ? 'zoekt-disabled' : 'advanced-disabled';
    },
    useAdvancedOrZoekt() {
      const repoRef = this.query.repository_ref;
      switch (this.searchLevel) {
        case SEARCH_LEVEL_GLOBAL:
        case SEARCH_LEVEL_GROUP:
          return true;
        case SEARCH_LEVEL_PROJECT: {
          if (this.currentScope !== SCOPE_BLOB) {
            return true;
          }
          return !repoRef || repoRef === this.defaultBranchName;
        }
        default:
          return false;
      }
    },
    isFallBacktoBasicSearch() {
      return !this.useAdvancedOrZoekt && (this.advancedSearchAvailable || this.zoektAvailable);
    },
    isBasicSearch() {
      return this.searchType === BASIC_SEARCH_TYPE;
    },
    disabledMessage() {
      return this.zoektAvailable
        ? s__(
            'GlobalSearch|%{linkStart}Exact code search (powered by Zoekt)%{linkEnd} is disabled since %{ref_elem} is not the default branch. %{docs_link}',
          )
        : __(
            '%{linkStart}Advanced search%{linkEnd} is disabled since %{ref_elem} is not the default branch. %{docs_link}',
          );
    },
    helpUrl() {
      return this.isZoekt ? this.$options.zoektHelpUrl : this.$options.advancedSearchHelpUrl;
    },
    enabledMessage() {
      return this.isZoekt
        ? s__('GlobalSearch|%{linkStart}Exact code search (powered by Zoekt)%{linkEnd} is enabled.')
        : __('%{linkStart}Advanced search%{linkEnd} is enabled.');
    },
    syntaxHelpUrl() {
      return this.zoektAvailable
        ? this.$options.zoektSyntaxHelpUrl
        : this.$options.advancedSearchSyntaxHelpUrl;
    },
  },
};
</script>

<template>
  <div class="gl-text-subtle">
    <div v-if="isBasicSearch" data-testid="basic">
      <div v-if="isFallBacktoBasicSearch" :data-testid="disabledTestId">
        <gl-sprintf :message="disabledMessage">
          <template #link="{ content }">
            <gl-link :href="helpUrl" target="_blank" data-testid="docs-link">{{ content }}</gl-link>
          </template>
          <template #ref_elem>
            <code v-gl-tooltip :title="query.repository_ref">{{ query.repository_ref }}</code>
          </template>
          <template #docs_link>
            <gl-link :href="syntaxHelpUrl" target="_blank" data-testid="syntax-docs-link"
              >{{ __('Learn more.') }}
            </gl-link>
          </template>
        </gl-sprintf>
      </div>
    </div>
    <div v-else :data-testid="enabledTestId">
      <gl-sprintf :message="enabledMessage">
        <template #link="{ content }">
          <gl-link :href="helpUrl" target="_blank" data-testid="docs-link">{{ content }}</gl-link>
        </template>
      </gl-sprintf>
    </div>
  </div>
</template>
