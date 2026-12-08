<script>
import { s__ } from '~/locale';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import BaseSearchToken from './tracing_base_search_token.vue';

export default {
  name: 'AttributeSearchToken',
  components: {
    BaseSearchToken,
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
        placeholder: `${s__('Tracing|name')}=${s__('Tracing|value')}`,
      };
    },
  },
};
</script>

<template>
  <base-search-token
    v-bind="$attrs"
    :active="active"
    :config="config"
    :value="value"
    :data-segment-input-attributes="inputAttributes"
    v-on="glListeners()"
  />
</template>
