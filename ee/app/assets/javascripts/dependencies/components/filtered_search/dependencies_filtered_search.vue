<script>
import { GlFilteredSearch } from '@gitlab/ui';
// eslint-disable-next-line no-restricted-imports
import { mapActions, mapState } from 'vuex';
import { NAMESPACE_PROJECT } from '../../constants';

const REF_SCOPED_TOKEN_TYPES = ['malware', 'component_activity'];

export default {
  name: 'DependenciesFilteredSearch',
  components: {
    GlFilteredSearch,
  },
  inject: ['namespaceType'],
  props: {
    filteredSearchId: {
      type: String,
      required: true,
    },
    tokens: {
      type: Array,
      required: true,
    },
    value: {
      type: Array,
      required: false,
      default: () => [],
    },
  },
  computed: {
    ...mapState(['searchFilterParameters']),
    // Temporary until https://gitlab.com/gitlab-org/gitlab/-/work_items/612168 (malware) and
    // https://gitlab.com/gitlab-org/gitlab/-/work_items/628673 (policy violations): both go out
    // of scope under a tracked ref filter, so each token narrows its own options from this.
    availableTokens() {
      const appliedTrackedRefs = this.searchFilterParameters?.trackedRefIds || [];

      return this.tokens.map((token) =>
        REF_SCOPED_TOKEN_TYPES.includes(token.type) ? { ...token, appliedTrackedRefs } : token,
      );
    },
  },
  methods: {
    ...mapActions([
      'setSearchFilterParameters',
      'fetchDependencies',
      'fetchDependenciesViaGraphQL',
    ]),
    fetchDependenciesWithFeatureFlag() {
      if (this.namespaceType === NAMESPACE_PROJECT) {
        this.fetchDependenciesViaGraphQL();
      } else {
        this.fetchDependencies({ page: 1 });
      }
    },
  },
};
</script>

<template>
  <gl-filtered-search
    :id="filteredSearchId"
    :value="value"
    :placeholder="s__('Dependencies|Search or filter dependencies…')"
    :available-tokens="availableTokens"
    terms-as-tokens
    @input="setSearchFilterParameters"
    @submit="fetchDependenciesWithFeatureFlag"
  />
</template>
