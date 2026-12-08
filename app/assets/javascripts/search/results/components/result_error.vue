<script>
import { GlEmptyState, GlSprintf, GlLink } from '@gitlab/ui';
import emptySearchSVG from '@gitlab/svgs/dist/illustrations/empty-state/empty-search-md.svg';
import { s__ } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';
import { ZOEKT_BACKEND_ERROR_IDENTIFIERS } from '../constants';

export default {
  name: 'GlobalSearchResultsError',
  components: {
    GlEmptyState,
    GlSprintf,
    GlLink,
  },
  props: {
    error: {
      type: Error,
      required: false,
      default: null,
    },
  },
  computed: {
    syntaxHelplink() {
      return helpPagePath('user/search/exact_code_search.md', { anchor: 'syntax' });
    },
    errorType() {
      const errorType = this.error?.graphQLErrors?.[0]?.extensions?.error_type;
      return ZOEKT_BACKEND_ERROR_IDENTIFIERS.includes(errorType) ? 'network' : 'default';
    },
    errorTitle() {
      return s__('SearchError|A problem has occurred');
    },
    errorDescription() {
      if (this.errorType === 'network') {
        return s__('SearchError|Cannot connect to the Zoekt');
      }
      return s__(
        'SearchError|To resolve the problem, check the query syntax and try again. %{linkStart}What is the supported syntax%{linkEnd}',
      );
    },
    showSyntaxLink() {
      return this.errorType === 'default';
    },
  },
  emptySearchSVG,
};
</script>

<template>
  <gl-empty-state
    :title="errorTitle"
    :svg-path="$options.emptySearchSVG"
    :description="s__('SearchError|No results found')"
  >
    <template #description>
      <gl-sprintf v-if="showSyntaxLink" :message="errorDescription">
        <template #link="{ content }">
          <gl-link :href="syntaxHelplink" target="_blank" data-testid="syntax-link">
            {{ content }}
          </gl-link>
        </template>
      </gl-sprintf>
      <div v-else>{{ errorDescription }}</div>
    </template>
  </gl-empty-state>
</template>
