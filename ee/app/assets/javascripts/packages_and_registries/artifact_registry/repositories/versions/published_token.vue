<script>
import { GlDropdownText, GlFilteredSearchToken } from '@gitlab/ui';
import { glListenersMixin } from '~/lib/utils/vue3compat/gl_listeners_mixin';
import { formatNumber, n__, sprintf } from '~/locale';
import { toPublishedDays } from './list_filters';

export default {
  name: 'ArtifactRegistryPublishedToken',
  components: {
    GlDropdownText,
    GlFilteredSearchToken,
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
  methods: {
    // A value the toolbar refuses renders as typed, so the token shows what will not apply.
    viewText(data) {
      const days = toPublishedDays(data);
      if (days === null) return data;

      return sprintf(
        n__('ArtifactRegistry|%{count} day ago', 'ArtifactRegistry|%{count} days ago', days),
        {
          count: formatNumber(days),
        },
      );
    },
  },
};
</script>

<template>
  <gl-filtered-search-token
    :active="active"
    :config="config"
    :value="value"
    v-bind="$attrs"
    v-on="glListeners()"
  >
    <template #view="{ inputValue }">{{ viewText(inputValue) }}</template>
    <template #suggestions>
      <gl-dropdown-text>{{ s__('ArtifactRegistry|Enter a number of days') }}</gl-dropdown-text>
    </template>
  </gl-filtered-search-token>
</template>
