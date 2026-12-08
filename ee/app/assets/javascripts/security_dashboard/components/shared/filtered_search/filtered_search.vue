<script>
import { nextTick } from 'vue';
import { GlFilteredSearch } from '@gitlab/ui';
import { isEqual } from 'lodash-es';
import {
  FILTERED_SEARCH_TERM,
  OPERATOR_NOT,
} from '~/vue_shared/components/filtered_search_bar/constants';
import { ALL_ID, TRACKED_REF_TYPE } from './constants';

export default {
  name: 'FilteredSearch',
  components: {
    GlFilteredSearch,
  },
  inject: {
    defaultBranchContext: {
      default: () => null,
    },
    dashboardType: {
      default: '',
    },
  },
  props: {
    tokens: {
      type: Array,
      required: true,
    },
  },
  emits: ['filters-changed', 'url-params-changed'],
  data() {
    return {
      value: [],
      // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168
      appliedTrackedRefs: [],
      filteredSearchKey: 0,
    };
  },
  computed: {
    filteredValue() {
      return this.value.filter(({ type }) => this.tokens.some((token) => token.type === type));
    },
    context() {
      return {
        defaultBranchContext: this.defaultBranchContext,
        dashboardType: this.dashboardType,
      };
    },
    selectedTrackedRefs() {
      return this.filteredValue.find(({ type }) => type === TRACKED_REF_TYPE)?.value.data ?? [];
    },
    // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168: default-branch-only
    // tokens read the last applied refs from their config, because a sibling's live value is
    // nulled while that sibling is being edited.
    availableTokens() {
      return this.tokens.map((token) =>
        token.defaultBranchOnly ? { ...token, appliedTrackedRefs: this.appliedTrackedRefs } : token,
      );
    },
  },
  watch: {
    // An attribute placeholder from the URL is removed when the loaded categories do not include its type.
    tokens() {
      const removedTypes = this.value
        .filter(({ type }) => type !== FILTERED_SEARCH_TERM && !this.getTokenDefinition(type))
        .map(({ type }) => type);
      if (!removedTypes.length) return;

      this.value = this.value.filter(({ type }) => !removedTypes.includes(type));
      this.updateUrlParams(removedTypes);
      this.emitFilters();
    },
  },
  created() {
    this.value = this.tokens.map(this.buildInitialValue).filter(({ value }) => value.data?.length);
    this.dropOutOfScopeValues();

    this.updateUrlParams();
    this.emitFilters();
  },
  methods: {
    buildInitialValue(token) {
      const params = new URLSearchParams(window.location.search);
      const parse = (key) => params.get(key)?.split(',').filter(Boolean);

      const includeValues = parse(token.type);
      const excludeValues = parse(`not[${token.type}]`);

      let urlValues;
      if (includeValues) {
        urlValues = includeValues;
      } else if (excludeValues) {
        urlValues = excludeValues;
      }

      let data;
      if (urlValues) {
        data = token.token?.parseQueryParams?.(urlValues, token) ?? urlValues;
      } else {
        data = this.getDefaultValues(token);
      }

      return {
        type: token.type,
        value: {
          data,
          operator: excludeValues && !includeValues ? OPERATOR_NOT : token.operators[0].value,
        },
      };
    },
    getDefaultValues(tokenDef) {
      return tokenDef.token?.defaultValues?.({ ...this.context, config: tokenDef }) ?? [];
    },
    getSelectedValue(type) {
      const token = this.value.find((t) => t.type === type);
      return token?.value || {};
    },
    getTokenDefinition(type) {
      return this.tokens.find((token) => token.type === type);
    },
    getTokenComponent(type) {
      return this.getTokenDefinition(type)?.token;
    },
    transformFilters(type, { data, operator }, filters) {
      const token = this.getTokenComponent(type);
      // GlFilteredSearch nulls a token's data while it is being edited; a sibling token's
      // destroy can trigger an update in that state. Treat it as an empty selection.
      const values = data ?? [];
      if (token?.transformFilters) {
        return token.transformFilters(values, { filters, operator, type, ...this.context });
      }
      return {
        [type]: Array.isArray(values) ? values.filter((i) => i !== ALL_ID) : values,
      };
    },
    transformQueryParams(type, data) {
      const tokenDef = this.getTokenDefinition(type);
      const component = tokenDef?.token;
      // Data is null while the token is being edited and undefined when it was destroyed.
      const values = data ?? [];
      if (isEqual(values, this.getDefaultValues(tokenDef))) return undefined;

      if (component?.transformQueryParams) {
        return component.transformQueryParams(values, tokenDef);
      }
      return Array.isArray(values) ? values.join(',') : values;
    },
    // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168 (malware) and
    // https://gitlab.com/gitlab-org/gitlab/-/issues/644820 (security context): a
    // default-branch-only filter cannot be applied next to a ref it has no data for.
    isOutOfScope(tokenType) {
      if (!this.getTokenDefinition(tokenType)?.defaultBranchOnly) return false;

      return !this.selectedTrackedRefs.every(
        (ref) => ref !== ALL_ID && ref.id === this.defaultBranchContext?.id,
      );
    },
    // Dropped here in one pass: tokens that destroy themselves in the same tick remove each
    // other's neighbours, because GlFilteredSearch destroys by render-time index.
    dropOutOfScopeValues() {
      const outOfScopeTypes = this.value.map(({ type }) => type).filter(this.isOutOfScope);
      if (!outOfScopeTypes.length) return;

      this.value = this.value.filter(({ type }) => !outOfScopeTypes.includes(type));
      // GlFilteredSearch keeps its active token index when the value shrinks from outside, which
      // can leave it without its trailing input. A remount resets the index. Drop the `key` once
      // https://gitlab.com/gitlab-org/gitlab-services/design.gitlab.com/-/work_items/3803 is fixed.
      this.filteredSearchKey += 1;
    },
    emitFilters() {
      const filters = {};
      for (const { type, value } of this.filteredValue) {
        Object.assign(filters, this.transformFilters(type, value, filters));
      }

      this.appliedTrackedRefs = this.selectedTrackedRefs;
      this.$emit('filters-changed', filters);
    },
    updateUrlParams(removedTypes = []) {
      const params = {};

      const clearParamsFor = (type) => {
        params[type] = undefined;
        params[`not[${type}]`] = undefined;
      };

      // The removed types are no longer in `tokens`, so their params have to be cleared explicitly.
      for (const removedType of removedTypes) {
        clearParamsFor(removedType);
      }

      for (const { type } of this.tokens) {
        const { data, operator } = this.getSelectedValue(type);
        const value = this.transformQueryParams(type, data);

        clearParamsFor(type);

        // "!=" uses the negation key (e.g. "not[severity]"), everything else
        // uses the standard key (e.g. "severity").
        if (operator === OPERATOR_NOT) {
          params[`not[${type}]`] = value;
        } else {
          params[type] = value;
        }
      }

      this.$emit('url-params-changed', params);
    },
    async update() {
      // Two nextTicks are needed because in Vue 3 compat mode, v-model updates
      // propagate asynchronously and a single nextTick is not sufficient for
      // this.value to reflect the latest state after token-complete/token-destroy events.
      await nextTick();
      await nextTick();
      this.dropOutOfScopeValues();
      this.updateUrlParams();
      this.emitFilters();
    },
  },
};
</script>
<template>
  <gl-filtered-search
    :key="filteredSearchKey"
    v-model="value"
    :placeholder="s__('SecurityReports|Filter results...')"
    :available-tokens="availableTokens"
    @token-complete="update"
    @token-destroy="update"
    @clear="update"
  />
</template>
