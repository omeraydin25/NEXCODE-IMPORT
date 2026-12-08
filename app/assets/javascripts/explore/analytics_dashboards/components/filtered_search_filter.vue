<script>
import { memoize, pick } from 'lodash-es';
import FilteredSearchBar from '~/vue_shared/components/filtered_search_bar/filtered_search_bar_root.vue';
import {
  TOKEN_TITLE_ASSIGNEE,
  TOKEN_TITLE_AUTHOR,
  TOKEN_TITLE_LABEL,
  TOKEN_TITLE_MILESTONE,
  TOKEN_TITLE_SOURCE_BRANCH,
  TOKEN_TITLE_TARGET_BRANCH,
  TOKEN_TYPE_ASSIGNEE,
  TOKEN_TYPE_AUTHOR,
  TOKEN_TYPE_LABEL,
  TOKEN_TYPE_MILESTONE,
  TOKEN_TYPE_SOURCE_BRANCH,
  TOKEN_TYPE_TARGET_BRANCH,
} from '~/vue_shared/components/filtered_search_bar/constants';
import MilestoneToken from '~/vue_shared/components/filtered_search_bar/tokens/milestone_token.vue';
import LabelToken from '~/vue_shared/components/filtered_search_bar/tokens/label_token.vue';
import UserToken from '~/vue_shared/components/filtered_search_bar/tokens/user_token.vue';
import BranchToken from '~/vue_shared/components/filtered_search_bar/tokens/branch_token.vue';
import {
  prepareTokens,
  processFilters,
} from '~/vue_shared/components/filtered_search_bar/filtered_search_utils';
import axios from '~/lib/utils/axios_utils';
import { dasherize } from '~/lib/utils/text_utility';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import {
  autocompleteMergeRequestSourceBranchesPath,
  autocompleteMergeRequestTargetBranchesPath,
} from '~/lib/utils/path_helpers/autocomplete';
import searchLabelsQuery from '../graphql/search_labels.query.graphql';
import searchBranchesQuery from '../graphql/search_branches.query.graphql';
import {
  FILTERED_SEARCH_MAX_LABELS,
  FILTERED_SEARCH_OPERATORS,
  FILTERED_SEARCH_PROJECT_ONLY_TOKENS,
  FILTERED_SEARCH_SUPPORTED_TOKENS,
  FILTERED_SEARCH_TOKEN_OPERATORS,
} from './constants';

export default {
  name: 'FilteredSearchFilter',
  components: {
    FilteredSearchBar,
  },
  inject: {
    namespaceFullPath: {
      type: String,
      default: '',
    },
    isProject: {
      type: Boolean,
    },
    namespaceId: {
      default: null,
    },
  },
  props: {
    options: {
      type: Array,
      required: false,
      default: () => [],
    },
    initialFilterValue: {
      type: Object,
      required: false,
      default: () => {},
    },
    // Suggests the branches of the namespace's merge requests, which a group has too, instead
    // of a project's repository branches. Needs the `namespaceId` injection.
    branchesFromMergeRequests: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['change'],
  computed: {
    namespaceType() {
      return this.isProject ? 'project' : 'group';
    },
    defaultTokens() {
      const { isProject, namespaceFullPath: fullPath } = this;

      return [
        {
          icon: 'milestone',
          title: TOKEN_TITLE_MILESTONE,
          type: TOKEN_TYPE_MILESTONE,
          token: MilestoneToken,
          unique: true,
          symbol: '%',
          fullPath,
          isProject,
        },
        {
          icon: 'labels',
          title: TOKEN_TITLE_LABEL,
          type: TOKEN_TYPE_LABEL,
          token: LabelToken,
          unique: false,
          symbol: '~',
          maxSuggestions: FILTERED_SEARCH_MAX_LABELS,
          fetchLabels: this.fetchLabels,
        },
        {
          icon: 'pencil',
          title: TOKEN_TITLE_AUTHOR,
          type: TOKEN_TYPE_AUTHOR,
          token: UserToken,
          dataType: 'user',
          unique: true,
          fullPath,
          isProject,
        },
        {
          icon: 'user',
          title: TOKEN_TITLE_ASSIGNEE,
          type: TOKEN_TYPE_ASSIGNEE,
          token: UserToken,
          dataType: 'user',
          unique: false,
          fullPath,
          isProject,
        },
      ];
    },
    availableTokens() {
      return [
        ...this.defaultTokens,
        {
          icon: 'branch',
          title: TOKEN_TITLE_SOURCE_BRANCH,
          type: TOKEN_TYPE_SOURCE_BRANCH,
          token: BranchToken,
          unique: true,
          operators: FILTERED_SEARCH_TOKEN_OPERATORS[TOKEN_TYPE_SOURCE_BRANCH],
          fetchBranches: this.fetchSourceBranches,
        },
        {
          icon: 'branch',
          title: TOKEN_TITLE_TARGET_BRANCH,
          type: TOKEN_TYPE_TARGET_BRANCH,
          token: BranchToken,
          unique: true,
          operators: FILTERED_SEARCH_TOKEN_OPERATORS[TOKEN_TYPE_TARGET_BRANCH],
          fetchBranches: this.fetchTargetBranches,
        },
      ].filter(({ type }) => {
        if (this.isProject || this.branchesFromMergeRequests) return true;

        return !FILTERED_SEARCH_PROJECT_ONLY_TOKENS.includes(type);
      });
    },
    tokens() {
      const { options, defaultTokens, availableTokens } = this;

      if (!options.length) return defaultTokens;

      return options.reduce((acc, tokenOption) => {
        const availableToken = availableTokens.find(
          ({ type }) => dasherize(tokenOption.token) === type,
        );

        if (availableToken) {
          const { token, operator, ...restTokenOptionProps } = tokenOption;
          const operators = FILTERED_SEARCH_OPERATORS[operator] ?? availableToken.operators;

          return [...acc, { ...availableToken, operators, ...restTokenOptionProps }];
        }

        return acc;
      }, []);
    },
    formattedInitialFilterValue() {
      return prepareTokens(this.initialFilterValue);
    },
  },
  created() {
    const cacheKey = (url, params) => JSON.stringify([url, params]);

    this.fetchBranchList = memoize((url, params) => {
      const request = axios.get(url, { params });
      // Dropped on failure, so the next fetch retries.
      request.catch(() => this.fetchBranchList.cache.delete(cacheKey(url, params)));
      return request;
    }, cacheKey);
  },
  methods: {
    handleFilter(filters) {
      const sanitizedFilters = pick(processFilters(filters), FILTERED_SEARCH_SUPPORTED_TOKENS);

      this.$emit('change', sanitizedFilters);
    },
    fetchLabels(search) {
      return this.$apollo
        .query({
          query: searchLabelsQuery,
          variables: {
            search,
            fullPath: this.namespaceFullPath,
            isProject: this.isProject,
          },
        })
        .then(({ data }) => data?.[this.namespaceType]?.labels?.nodes ?? []);
    },
    fetchSourceBranches(search) {
      if (!this.branchesFromMergeRequests) return this.fetchRepositoryBranches(search);

      return this.fetchMergeRequestBranches(autocompleteMergeRequestSourceBranchesPath, search);
    },
    fetchTargetBranches(search) {
      if (!this.branchesFromMergeRequests) return this.fetchRepositoryBranches(search);

      return this.fetchMergeRequestBranches(autocompleteMergeRequestTargetBranchesPath, search);
    },
    fetchRepositoryBranches(searchTerm) {
      return this.$apollo
        .query({
          query: searchBranchesQuery,
          variables: {
            searchPattern: searchTerm ? `*${searchTerm}*` : '*',
            fullPath: this.namespaceFullPath,
          },
        })
        .then(({ data }) => {
          const branchNames = data?.project?.repository?.branchNames ?? [];

          return { data: branchNames.map((name) => ({ name })) };
        });
    },
    // The endpoint lists the branches of a group's or project's most recently updated merge
    // requests and takes no search term, so the search is applied here and each list is
    // requested once.
    async fetchMergeRequestBranches(pathHelper, search) {
      const id = getIdFromGraphQLId(this.namespaceId);
      if (!id) return { data: [] };

      const { data } = await this.fetchBranchList(pathHelper({ format: 'json' }), {
        [`${this.namespaceType}_id`]: id,
      });
      const term = search?.toLowerCase() ?? '';

      return {
        data: data
          .filter(({ title }) => title.toLowerCase().includes(term))
          .map(({ title }) => ({ name: title })),
      };
    },
  },
};
</script>

<template>
  <filtered-search-bar
    data-testid="dashboard-filters-filtered-search"
    :tokens="tokens"
    :namespace="namespaceFullPath"
    :initial-filter-value="formattedInitialFilterValue"
    recent-searches-storage-key="analytics-dashboard"
    :search-input-placeholder="__('Filter results')"
    terms-as-tokens
    @on-filter="handleFilter"
  />
</template>
