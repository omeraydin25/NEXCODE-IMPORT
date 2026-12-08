<script>
import { GlFilteredSearchToken } from '@gitlab/ui';
import { getSelectedOptionsText } from '~/lib/utils/listbox_helpers';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import { ALL_ID } from '../constants';
import SearchSuggestion from '../components/search_suggestion.vue';

export default {
  name: 'SecurityContextToken',
  // The API treats an empty list as using the filter, so an empty selection omits the variable.
  transformFilters: (values, { type }) => ({
    [type]: values.length ? values : undefined,
  }),
  parseQueryParams: (values, config) =>
    config.items.map(({ value }) => value).filter((value) => values.includes(value)),
  components: {
    GlFilteredSearchToken,
    SearchSuggestion,
  },
  mixins: [glListenersMixin],
  inject: {
    defaultBranchContext: {
      default: () => null,
    },
  },
  props: {
    config: {
      type: Object,
      required: true,
    },
    value: {
      type: Object,
      required: true,
    },
    active: {
      type: Boolean,
      required: true,
    },
  },
  data() {
    return {
      selectedValues: [...(this.value.data || [])],
    };
  },
  computed: {
    toggleText() {
      return getSelectedOptionsText({
        options: this.config.items,
        selected: this.selectedValues,
        placeholder: this.config.title,
        maxOptionsShown: 2,
      });
    },
    // Temporary until https://gitlab.com/gitlab-org/gitlab/-/issues/612168: security context
    // only exists on the default ref. The filter bar drops a value that goes out of scope.
    isCompatibleWithAppliedTrackedRefFilter() {
      const defaultId = this.defaultBranchContext?.id;

      return (this.config.appliedTrackedRefs ?? []).every(
        (ref) => ref !== ALL_ID && ref.id === defaultId,
      );
    },
  },
  methods: {
    toggleSelected(selectedValue) {
      if (this.selectedValues.includes(selectedValue)) {
        this.selectedValues = this.selectedValues.filter((value) => value !== selectedValue);
      } else {
        this.selectedValues.push(selectedValue);
      }
    },
  },
};
</script>

<template>
  <gl-filtered-search-token
    :config="config"
    v-bind="{ ...$props, ...$attrs }"
    :multi-select-values="selectedValues"
    v-on="glListeners()"
    @select="toggleSelected"
  >
    <template #view>
      <span data-testid="security-context-token-placeholder">{{ toggleText }}</span>
    </template>
    <template #suggestions>
      <div
        v-if="!isCompatibleWithAppliedTrackedRefFilter"
        class="gl-p-2 gl-text-subtle"
        data-testid="security-context-blocked-by-ref"
      >
        {{ s__('SecurityReports|To use this filter, remove the filter for other tracked refs') }}
      </div>
      <search-suggestion
        v-for="item in config.items"
        v-else
        :key="item.value"
        :value="item.value"
        :text="item.text"
        :selected="selectedValues.includes(item.value)"
        :tooltip-text="item.tooltip"
        :data-testid="`suggestion-${item.value}`"
      />
    </template>
  </gl-filtered-search-token>
</template>
