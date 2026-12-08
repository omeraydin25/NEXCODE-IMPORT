<script>
import { GlCollapsibleListbox, GlSearchBoxByType } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { n__, s__ } from '~/locale';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import { DUO_MESSAGE_KINDS } from 'ee/ai/duo_agents_platform/constants';

export default {
  name: 'AgentActivityLogsToolbar',
  components: {
    GlCollapsibleListbox,
    GlSearchBoxByType,
  },
  props: {
    selectedKinds: {
      type: Array,
      required: false,
      default: () => [],
    },
    searchTerm: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['kinds-change', 'search-change'],
  data() {
    return {
      labelId: uniqueId('message-kinds-label-'),
    };
  },
  computed: {
    toggleText() {
      const { length } = this.selectedKinds;

      if (length === 0 || length === DUO_MESSAGE_KINDS.length) {
        return s__('DuoAgentPlatform|All types');
      }

      if (length === 1) {
        return DUO_MESSAGE_KINDS.find(({ value }) => value === this.selectedKinds[0]).text;
      }

      return n__('DuoAgentPlatform|%d type', 'DuoAgentPlatform|%d types', length);
    },
  },
  methods: {
    onSelect(kinds) {
      this.$emit('kinds-change', kinds);
    },
  },
  DEFAULT_DEBOUNCE_AND_THROTTLE_MS,
  DUO_MESSAGE_KINDS,
};
</script>

<template>
  <div
    role="search"
    class="gl-flex gl-flex-wrap gl-items-center gl-justify-end gl-gap-3"
    data-testid="activity-logs-toolbar"
  >
    <gl-search-box-by-type
      class="gl-grow"
      :value="searchTerm"
      :debounce="$options.DEFAULT_DEBOUNCE_AND_THROTTLE_MS"
      :placeholder="s__('DuoAgentPlatform|Find in log')"
      data-testid="find-in-log"
      @input="$emit('search-change', $event)"
    />
    <span :id="labelId" class="gl-sr-only" data-testid="message-kinds-label">{{
      s__('DuoAgentPlatform|Filter by type')
    }}</span>
    <gl-collapsible-listbox
      :items="$options.DUO_MESSAGE_KINDS"
      :selected="selectedKinds"
      :toggle-text="toggleText"
      :toggle-aria-labelled-by="labelId"
      :header-text="s__('DuoAgentPlatform|Filter by type')"
      :reset-button-label="__('Clear')"
      icon="filter"
      size="small"
      multiple
      data-testid="message-kinds-listbox"
      @select="onSelect"
      @reset="onSelect([])"
    />
  </div>
</template>
