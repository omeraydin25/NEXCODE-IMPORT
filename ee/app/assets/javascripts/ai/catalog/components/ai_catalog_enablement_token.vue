<script>
import { GlFilteredSearchSuggestion, GlIcon, GlIntersperse } from '@gitlab/ui';
import BaseToken from '~/vue_shared/components/filtered_search_bar/tokens/base_token.vue';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';

export default {
  name: 'AiCatalogEnablementToken',
  components: {
    BaseToken,
    GlFilteredSearchSuggestion,
    GlIcon,
    GlIntersperse,
  },
  mixins: [glListenersMixin],
  props: {
    active: {
      type: Boolean,
      required: true,
    },
    config: {
      type: Object,
      required: true,
    },
    value: {
      type: Object,
      required: true,
    },
  },
  computed: {
    // GlFilteredSearchToken renders `config.options` itself, bypassing BaseToken's multi-select handling.
    baseTokenConfig() {
      const { options, ...config } = this.config;
      return config;
    },
  },
  methods: {
    getOptionTitle(value) {
      return this.config.options.find((option) => option.value === value)?.title || value;
    },
  },
};
</script>

<template>
  <base-token
    :config="baseTokenConfig"
    :value="value"
    :active="active"
    :suggestions="config.options"
    :value-identifier="(option) => option.value"
    v-bind="$attrs"
    v-on="glListeners()"
  >
    <template #view="{ viewTokenProps: { inputValue, activeTokenValue, selectedTokens } }">
      <gl-intersperse v-if="selectedTokens.length > 0" separator=", ">
        <span v-for="token in selectedTokens" :key="token">{{ getOptionTitle(token) }}</span>
      </gl-intersperse>
      <template v-else>
        {{ activeTokenValue ? activeTokenValue.title : inputValue }}
      </template>
    </template>
    <template #suggestions-list="{ suggestions, selections = [] }">
      <gl-filtered-search-suggestion
        v-for="option in suggestions"
        :key="option.value"
        :value="option.value"
      >
        <div
          class="gl-flex gl-items-center"
          :class="{ 'gl-pl-6': !selections.includes(option.value) }"
        >
          <gl-icon
            v-if="selections.includes(option.value)"
            name="check"
            class="gl-mr-3 gl-shrink-0"
            variant="subtle"
          />
          <gl-icon :name="option.icon" class="gl-mr-3 gl-shrink-0" variant="subtle" />
          {{ option.title }}
        </div>
      </gl-filtered-search-suggestion>
    </template>
  </base-token>
</template>
