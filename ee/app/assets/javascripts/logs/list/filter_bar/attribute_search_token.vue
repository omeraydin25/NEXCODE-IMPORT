<script>
import BaseToken from '~/vue_shared/components/filtered_search_bar/tokens/base_token.vue';
import { s__ } from '~/locale';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';

export default {
  name: 'LogsAttributeSearchToken',
  components: {
    BaseToken,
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
    inputAttributes() {
      return {
        placeholder: `${s__('ObservabilityLogs|name')}=${s__('ObservabilityLogs|value')}`,
      };
    },
    tokenConfig() {
      return {
        ...this.config,
        suggestionsDisabled: true,
      };
    },
  },
};
</script>

<template>
  <base-token
    v-bind="$attrs"
    :active="active"
    :config="tokenConfig"
    :value="value"
    :data-segment-input-attributes="inputAttributes"
    v-on="glListeners()"
  />
</template>
